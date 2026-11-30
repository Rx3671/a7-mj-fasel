import 'dart:async';
import 'dart:convert' show utf8;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'package:fasel_plus/firebase_options.dart';
import 'package:fasel_plus/services/resume_store.dart';
import 'package:fasel_plus/services/watchlist_store.dart';

/// Best-effort cloud mirror for the local account and its data.
///
/// The app is local-first: the local account is the gate and the source of
/// truth. This service *mirrors* everything to a **single** Firestore document
/// per user (`users/{uid}`) so the whole profile and all three lists travel in
/// one read / one write — the cheapest shape on the free tier, and the least
/// likely to be rate-limited.
///
/// Every operation is guarded: on Windows (desktop preview), or when Firebase is
/// unreachable or misconfigured, the service stays `disabled` and the app keeps
/// working locally.
///
/// Security: the password is stored only as a SHA-256 hash. Firebase Auth keeps
/// the actual credential; the document never contains a recoverable password.
class CloudAccount {
  CloudAccount._();

  static CloudAccount instance = CloudAccount._();

  bool _enabled = false;
  bool _initStarted = false;
  Timer? _syncTimer;

  /// Coalesces the frequent progress writes (a position update fires on every
  /// seek) into one cloud write at most this often.
  static const Duration _debounce = Duration(seconds: 4);

  FirebaseAuth get auth => FirebaseAuth.instance;
  FirebaseFirestore get firestore => FirebaseFirestore.instance;

  /// True once Firebase initialised successfully on this platform.
  bool get enabled => _enabled;

  /// Initialises Firebase. Safe to call repeatedly; false when the platform
  /// cannot run Firebase (Windows desktop preview).
  Future<bool> init() async {
    if (_initStarted) return _enabled;
    _initStarted = true;
    try {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
      _enabled = true;
      debugPrint('[Cloud] Firebase ready');
    } catch (e) {
      _enabled = false;
      debugPrint('[Cloud] Firebase unavailable, staying local-only: $e');
    }
    return _enabled;
  }

  // ──────────────────────────────────────────────────────────────────────────
  // IDENTITY
  // ──────────────────────────────────────────────────────────────────────────

  /// Creates the Firebase account, falling back to sign-in when it already
  /// exists (the local account was made offline, or on another install).
  Future<void> register({
    required String email,
    required String password,
    required String name,
    required String avatarUrl,
    required DateTime createdAt,
  }) async {
    if (!await init()) return;
    final user = await _createOrSignIn(email, password);
    if (user == null) return;
    try {
      await _doc(user.uid).set({
        'schemaVersion': 1,
        'email': email,
        'name': name,
        'avatar': avatarUrl,
        'createdAt': createdAt.toIso8601String(),
        'passwordHash': _hash(password),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      debugPrint('[Cloud] registered $email');
    } catch (e) {
      debugPrint('[Cloud] register mirror failed: $e');
    }
  }

  /// Signs into Firebase, creating the cloud account when this device has a
  /// local one that Firebase has never seen.
  ///
  /// This is what makes the manual e-mail/password path produce a real Firebase
  /// session: a local account created before Firebase existed (or while offline)
  /// would otherwise sign in locally and never sync.
  Future<bool> signIn(String email, String password) async {
    if (!await init()) return false;
    final user = await _createOrSignIn(email, password);
    if (user == null) return false;
    try {
      await _doc(user.uid).set({
        'schemaVersion': 1,
        'email': email,
        'passwordHash': _hash(password),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('[Cloud] sign-in profile merge failed: $e');
    }
    return true;
  }

  /// Sign in, or create the account when Firebase has never seen this e-mail.
  ///
  /// Returns null when Firebase is unavailable or the password is wrong for an
  /// account that does exist.
  Future<User?> _createOrSignIn(String email, String password) async {
    final auth = FirebaseAuth.instance;
    try {
      final cred = await auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      return cred.user;
    } on FirebaseAuthException catch (e) {
      // Wrong password on an existing account: do not silently rewrite it.
      if (e.code == 'wrong-password') {
        debugPrint('[Cloud] wrong cloud password for $email');
        return null;
      }
      // Either the user does not exist, or the credential is invalid: try to
      // create, which is how an offline-made local account gets linked.
      try {
        final cred = await auth.createUserWithEmailAndPassword(
          email: email,
          password: password,
        );
        debugPrint('[Cloud] created missing cloud account for $email');
        return cred.user;
      } on FirebaseAuthException catch (createError) {
        debugPrint('[Cloud] create failed (${createError.code}) for $email');
        return null;
      }
    } catch (e) {
      debugPrint('[Cloud] auth failed: $e');
      return null;
    }
  }

  Future<void> pushProfile({
    required String name,
    required String avatarUrl,
  }) async {
    if (!await init()) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      await _doc(uid).set({
        'name': name,
        'avatar': avatarUrl,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('[Cloud] profile mirror failed: $e');
    }
  }

  Future<void> changePassword(String newPassword) async {
    if (!await init()) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      await user.updatePassword(newPassword);
      await _doc(user.uid).set({
        'passwordHash': _hash(newPassword),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('[Cloud] password mirror failed: $e');
    }
  }

  Future<void> signOut() async {
    if (!_enabled) return;
    try {
      await FirebaseAuth.instance.signOut();
    } catch (e) {
      debugPrint('[Cloud] sign-out failed: $e');
    }
  }

  Future<void> remove() async {
    if (!await init()) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      await _doc(user.uid).delete();
      await user.delete();
    } catch (e) {
      debugPrint('[Cloud] account removal failed: $e');
    }
  }

  // ──────────────────────────────────────────────────────────────────────────
  // DATA SYNC (single document, debounced)
  // ──────────────────────────────────────────────────────────────────────────

  /// Schedules a cloud write that folds the three local stores into the one
  /// user document. Rapid changes (progress ticks) collapse into one write.
  void scheduleDataSync() {
    if (!_enabled && !_initStarted) {
      unawaited(init().then((ok) {
        if (ok) scheduleDataSync();
      }));
      return;
    }
    if (!_enabled) return;
    _syncTimer?.cancel();
    _syncTimer = Timer(_debounce, () {
      unawaited(syncNow());
    });
  }

  /// Reads the local stores and writes them into `users/{uid}` in one shot.
  Future<void> syncNow() async {
    if (!await init()) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      final resume = await ResumeStore.all();
      final finished = await ResumeStore.finished();
      final watchlist = await WatchlistStore.rawItems();

      await _doc(uid).set({
        'watchlist': watchlist,
        'resume': resume.map((e) => e.toJson()).toList(),
        'finished': finished.map((e) => e.toJson()).toList(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      debugPrint(
        '[Cloud] synced watchlist=${watchlist.length} '
        'resume=${resume.length} finished=${finished.length}',
      );
    } catch (e) {
      debugPrint('[Cloud] data mirror failed: $e');
    }
  }

  /// Pulls the three lists and hydrates the local stores. Called after sign-in.
  Future<bool> hydrateLocal() async {
    if (!await init()) return false;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    try {
      final snap = await _doc(uid).get();
      final data = snap.data();
      if (data == null) return false;

      final watchlist = (data['watchlist'] as List?) ?? const [];
      for (final raw in watchlist) {
        if (raw is Map) {
          final json = Map<String, dynamic>.from(raw);
          await WatchlistStore.restore(json);
        }
      }

      final resume = (data['resume'] as List?) ?? const [];
      for (final raw in resume) {
        if (raw is Map) {
          await ResumeStore.restore(Map<String, dynamic>.from(raw));
        }
      }

      final finished = (data['finished'] as List?) ?? const [];
      for (final raw in finished) {
        if (raw is Map) {
          await ResumeStore.restoreFinished(Map<String, dynamic>.from(raw));
        }
      }
      debugPrint('[Cloud] hydrated local stores');
      return true;
    } catch (e) {
      debugPrint('[Cloud] hydration failed: $e');
      return false;
    }
  }

  DocumentReference<Map<String, dynamic>> _doc(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid);

  String _hash(String value) => sha256.convert(utf8.encode(value)).toString();
}
