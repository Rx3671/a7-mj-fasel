import 'dart:async';
import 'dart:math' show Random;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart' show debugPrint, defaultTargetPlatform;

import 'package:fasel_plus/firebase_options.dart';
import 'package:fasel_plus/services/resume_store.dart';
import 'package:fasel_plus/services/watchlist_store.dart';
import 'package:fasel_plus/services/subscription_access.dart';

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
  Future<bool>? _initialization;
  Timer? _syncTimer;
  Future<bool>? _playbackHydration;
  int _watchlistRevision = 0;
  int _syncedWatchlistRevision = 0;

  /// Coalesces the frequent progress writes (a position update fires on every
  /// seek) into one cloud write at most this often.
  static const Duration _debounce = Duration(seconds: 4);

  /// Non-forced cloud syncs are spaced at least this far apart. Position
  /// updates fire constantly while watching, and the free Firestore tier is
  /// tight on writes; pause/exit/lifecycle flushes ignore this gap.
  static const Duration _minCloudSyncGap = Duration(seconds: 60);

  DateTime? _lastCloudSyncAt;

  FirebaseAuth get auth => FirebaseAuth.instance;
  FirebaseFirestore get firestore => FirebaseFirestore.instance;

  /// True once Firebase initialised successfully on this platform.
  bool get enabled => _enabled;

  /// Initialises Firebase. Safe to call repeatedly; false when the platform
  /// cannot run Firebase (Windows desktop preview).
  Future<bool> init() => _initialization ??= _initialize();

  Future<bool> _initialize() async {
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
  Future<bool> register({
    required String email,
    required String password,
    required String name,
    required String avatarUrl,
    required DateTime createdAt,
    bool requireNew = false,
  }) async {
    if (!await init()) return false;
    User? user;
    if (requireNew) {
      try {
        user = (await auth.createUserWithEmailAndPassword(
          email: email,
          password: password,
        )).user;
      } on FirebaseAuthException catch (e) {
        debugPrint('[Cloud] registration failed (${e.code})');
        return false;
      } catch (e) {
        debugPrint('[Cloud] registration failed: $e');
        return false;
      }
    } else {
      user = await _createOrSignIn(email, password);
    }
    if (user == null) return false;
    try {
      await _doc(user.uid).set({
        'schemaVersion': 1,
        'email': email,
        'passwordHash': FieldValue.delete(),
        'name': name,
        'avatar': avatarUrl,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      // Register the device as part of account creation too: only the sign-in
      // path published it before, so a freshly created account never showed up on
      // the admin page.
      await publishDevice(email: email, name: name);
      await refreshRemoteUnlock();
      debugPrint('[Cloud] registered $email');
    } catch (e) {
      debugPrint('[Cloud] register mirror failed: $e');
    }
    return true;
  }

  /// Signs into Firebase, creating the cloud account when this device has a
  /// local one that Firebase has never seen.
  ///
  /// This is what makes the manual e-mail/password path produce a real Firebase
  /// session: a local account created before Firebase existed (or while offline)
  /// would otherwise sign in locally and never sync.
  Future<bool> signIn(
    String email,
    String password, {
    bool allowCreate = true,
  }) async {
    if (!await init()) return false;
    User? user;
    if (allowCreate) {
      user = await _createOrSignIn(email, password);
    } else {
      try {
        user = (await auth.signInWithEmailAndPassword(
          email: email,
          password: password,
        )).user;
      } on FirebaseAuthException catch (e) {
        debugPrint('[Cloud] sign-in failed (${e.code})');
        return false;
      } catch (e) {
        debugPrint('[Cloud] sign-in failed: $e');
        return false;
      }
    }
    if (user == null) return false;
    try {
      await _doc(user.uid).set({
        'schemaVersion': 1,
        'email': email,
        'passwordHash': FieldValue.delete(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      // Keep the admin page's device list current, and pick up any unlock the
      // operator granted while this install was offline.
      await publishDevice(email: email, name: '');
      await refreshRemoteUnlock();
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

  Future<bool> changePassword(
    String newPassword, {
    required String currentPassword,
  }) async {
    if (!await init()) return false;
    final user = FirebaseAuth.instance.currentUser;
    final email = user?.email;
    if (user == null || email == null) return false;
    try {
      final credential = EmailAuthProvider.credential(
        email: email,
        password: currentPassword,
      );
      await user.reauthenticateWithCredential(credential);
      await user.updatePassword(newPassword);
      await _doc(user.uid).set({
        'passwordHash': FieldValue.delete(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      return true;
    } catch (e) {
      debugPrint('[Cloud] password update failed: $e');
      return false;
    }
  }

  /// Changes the account email in Firebase Auth and mirrors it to Firestore.
  ///
  /// Returns an error message, or null on success. Requires the current
  /// password: Firebase demands a recent sign-in before it accepts an email
  /// update, and re-authentication is the proof.
  Future<String?> changeEmail({
    required String newEmail,
    required String password,
  }) async {
    if (!await init()) return 'السحابة غير متاحة حالياً، حاول لاحقاً';
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return 'لا توجد جلسة دخول';
    final oldEmail = user.email;
    if (oldEmail == null || oldEmail.isEmpty)
      return 'تعذّر تحديد البريد الحالي';

    // Google accounts carry their identity from Google; changing it here would
    // break the sign-in provider.
    final isGoogle = user.providerData.any((p) => p.providerId == 'google.com');
    if (isGoogle) return 'تغيير البريد غير متاح لحسابات Google';

    final mail = newEmail.trim().toLowerCase();
    try {
      final credential = EmailAuthProvider.credential(
        email: oldEmail,
        password: password,
      );
      await user.reauthenticateWithCredential(credential);

      // A clear message instead of the raw Firebase code for a taken address.
      final methods = await FirebaseAuth.instance.fetchSignInMethodsForEmail(
        mail,
      );
      if (methods.isNotEmpty) return 'هذا البريد مستخدم في حساب آخر';

      await user.updateEmail(mail);
      await _doc(user.uid).set({
        'email': mail,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      debugPrint('[Cloud] email changed to $mail');
      return null;
    } on FirebaseAuthException catch (e) {
      debugPrint('[Cloud] email change failed (${e.code})');
      return switch (e.code) {
        'wrong-password' => 'كلمة المرور الحالية غير صحيحة',
        'email-already-in-use' => 'هذا البريد مستخدم في حساب آخر',
        'invalid-email' => 'البريد الإلكتروني غير صحيح',
        'requires-recent-login' => 'أعد تسجيل الدخول ثم حاول مجدداً',
        _ => 'تعذّر تغيير البريد الإلكتروني',
      };
    } catch (e) {
      debugPrint('[Cloud] email change failed: $e');
      return 'تعذّر تغيير البريد الإلكتروني';
    }
  }

  // ── DEVICE REGISTRY (admin page) ──────────────────────────────────────────

  static const String _kDeviceId = 'device_id';
  static const String _kUnlockAllowed = 'device_unlock_allowed';

  /// Stable id for this install, created once and kept in preferences.
  Future<String> deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_kDeviceId);
    if (existing != null && existing.isNotEmpty) return existing;
    final created =
        'dev-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}-'
        '${Random().nextInt(1 << 32).toRadixString(36)}';
    await prefs.setString(_kDeviceId, created);
    return created;
  }

  /// Publishes this device so the admin page can list it and unlock it.
  Future<void> publishDevice({
    required String email,
    required String name,
  }) async {
    if (!await init()) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    // Device model and OS version are optional metadata; a failure to read them
    // (unsupported platform, e.g. the desktop preview) must never block the row.
    var model = '';
    var osVersion = '';
    try {
      final info = await DeviceInfoPlugin().deviceInfo;
      if (info is IosDeviceInfo) {
        model = info.utsname.machine;
        osVersion = info.systemVersion;
      } else if (info is AndroidDeviceInfo) {
        model = '${info.manufacturer} ${info.model}';
        osVersion = 'Android ${info.version.release}';
      } else {
        model = info.data['model']?.toString() ?? '';
        osVersion = info.data['systemVersion']?.toString() ?? '';
      }
    } catch (e) {
      debugPrint('[Cloud] device info read failed: $e');
    }

    try {
      final id = await deviceId();
      await FirebaseFirestore.instance.collection('devices').doc(id).set({
        'deviceId': id,
        'ownerUid': uid,
        'email': email.trim().toLowerCase(),
        'name': name,
        'platform': defaultTargetPlatform.name,
        'model': model,
        'osVersion': osVersion,
        'lastSeen': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      debugPrint('[Cloud] device published as $id ($model $osVersion)');
    } catch (e) {
      debugPrint('[Cloud] device publish failed: $e');
    }
  }

  /// Reads the admin's unlock decision for this device and stores it locally.
  ///
  /// Called after sign-in, while a session still exists to read the document.
  /// The decision is cached because the lock is enforced while signed out.
  Future<void> refreshRemoteUnlock() async {
    if (!await init()) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      final id = await deviceId();
      final snap = await FirebaseFirestore.instance
          .collection('devices')
          .doc(id)
          .get();
      final data = snap.data();
      if (data == null) return;
      if (data['allowNewAccount'] == true) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_kUnlockAllowed, true);
        debugPrint('[Cloud] admin unlocked this device');
      }
    } catch (e) {
      debugPrint('[Cloud] unlock check failed: $e');
    }
  }

  /// Consumes a cached unlock decision. True means a new account may be created.
  Future<bool> consumeUnlock() async {
    final prefs = await SharedPreferences.getInstance();
    final allowed = prefs.getBool(_kUnlockAllowed) ?? false;
    if (allowed) await prefs.remove(_kUnlockAllowed);
    return allowed;
  }

  /// Emails a Firebase password-reset link for [email].
  ///
  /// Returns true when Firebase accepted the request. The local account keeps its
  /// own password, but an account that was mirrored to Firebase can recover this
  /// way; otherwise the caller offers the delete-and-restart path.
  Future<bool> sendPasswordReset(String email) async {
    if (!await init()) return false;
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email.trim());
      debugPrint('[Cloud] password reset sent to $email');
      return true;
    } on FirebaseAuthException catch (e) {
      debugPrint('[Cloud] password reset failed (${e.code}) for $email');
      return false;
    } catch (e) {
      debugPrint('[Cloud] password reset failed: ');
      return false;
    }
  }

  /// True when Firebase has no account for [email].
  ///
  /// Used to release the one-account-per-device lock after the operator deleted
  /// the account from the Firebase console: a lock that cannot be cleared would
  /// leave the device permanently unusable.
  Future<bool> isAccountMissing(String email) async {
    if (!await init()) return false;
    try {
      final methods = await FirebaseAuth.instance.fetchSignInMethodsForEmail(
        email.trim(),
      );
      return methods.isEmpty;
    } catch (err) {
      // Enumeration protection or network failure: never release on a guess.
      debugPrint('[Cloud] account check failed: $err');
      return false;
    }
  }

  Future<void> signOut() async {
    if (!_enabled) return;
    _syncTimer?.cancel();
    _lastCloudSyncAt = null;
    _syncedWatchlistRevision = _watchlistRevision;
    final user = FirebaseAuth.instance.currentUser;
    final subscription = SubscriptionAccess();
    try {
      await subscription.endSession(user);
      await FirebaseAuth.instance.signOut();
    } catch (e) {
      debugPrint('[Cloud] sign-out failed: $e');
    } finally {
      subscription.close();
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
  void scheduleDataSync({bool watchlistChanged = true}) {
    if (watchlistChanged) _watchlistRevision++;
    if (!_enabled && _initialization == null) {
      unawaited(
        init().then((ok) {
          if (ok) scheduleDataSync(watchlistChanged: false);
        }),
      );
      return;
    }
    if (!_enabled || auth.currentUser == null) return;
    _syncTimer?.cancel();
    _syncTimer = Timer(_debounce, () {
      unawaited(syncNow());
    });
  }

  /// Writes immediately, bypassing the debounce and the minimum gap.
  ///
  /// Called on pause/exit/lifecycle changes so the final position reaches the
  /// cloud even when the app is suspended before the debounce fires.
  Future<void> flushNow() {
    _syncTimer?.cancel();
    _syncTimer = null;
    return syncNow(force: true);
  }

  /// Reads the local stores and writes them into `users/{uid}` in one shot.
  Future<void> syncNow({bool force = false}) async {
    if (!await init()) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    // While watching, keep at least the minimum gap between writes. A forced
    // flush (pause/exit) skips the gap.
    if (!force && _lastCloudSyncAt != null) {
      final remaining =
          _minCloudSyncGap - DateTime.now().difference(_lastCloudSyncAt!);
      if (remaining > Duration.zero) {
        _syncTimer?.cancel();
        _syncTimer = Timer(remaining, () => unawaited(syncNow()));
        return;
      }
    }
    _lastCloudSyncAt = DateTime.now();

    try {
      final resume = await ResumeStore.forSync();
      final finished = await ResumeStore.finishedForSync();
      final watchlistRevision = _watchlistRevision;
      final watchlist = watchlistRevision == _syncedWatchlistRevision
          ? null
          : await WatchlistStore.rawItems();
      if (auth.currentUser?.uid != uid) return;
      final doc = _doc(uid);
      await firestore.runTransaction((transaction) async {
        final data = (await transaction.get(doc)).data();
        if (auth.currentUser?.uid != uid) return;
        final mergedResume = _mergePlayback(
          data?['resume'],
          resume,
          ResumeStore.resumeRetention,
        );
        final mergedFinished = _mergePlayback(
          data?['finished'],
          finished,
          ResumeStore.finishedRetention,
        );
        for (final entry in mergedFinished.values) {
          final progress = mergedResume[entry.key];
          if (!entry.isFinishedRemoval &&
              progress != null &&
              !progress.updatedAt.isAfter(entry.updatedAt)) {
            mergedResume.remove(entry.key);
          }
        }
        transaction.set(doc, {
          if (watchlist != null && watchlistRevision == _watchlistRevision)
            'watchlist': watchlist,
          'resume': mergedResume.values.map((e) => e.toJson()).toList(),
          'finished': mergedFinished.values.map((e) => e.toJson()).toList(),
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      });
      if (auth.currentUser?.uid == uid &&
          watchlistRevision == _watchlistRevision) {
        _syncedWatchlistRevision = watchlistRevision;
      }
      debugPrint(
        '[Cloud] synced watchlist=${watchlist?.length ?? 0} '
        'resume=${resume.length} finished=${finished.length}',
      );
    } catch (e) {
      debugPrint('[Cloud] data mirror failed: $e');
      if (auth.currentUser?.uid == uid && !(_syncTimer?.isActive ?? false)) {
        _syncTimer = Timer(_minCloudSyncGap, () => unawaited(syncNow()));
      }
    }
  }

  static Iterable<Map<String, dynamic>> _playbackRows(Object? rows) sync* {
    if (rows is! List) return;
    for (final raw in rows) {
      if (raw is Map) yield Map<String, dynamic>.from(raw);
    }
  }

  static Map<String, ResumeEntry> _mergePlayback(
    Object? remote,
    List<ResumeEntry> local,
    Duration retention,
  ) {
    final merged = <String, ResumeEntry>{};
    final cutoff = DateTime.now().subtract(retention);
    for (final entry in [
      ..._playbackRows(remote).map(ResumeEntry.fromJson).nonNulls,
      ...local,
    ]) {
      if (entry.updatedAt.isBefore(cutoff)) continue;
      final existing = merged[entry.key];
      if (existing == null || entry.updatedAt.isAfter(existing.updatedAt)) {
        merged[entry.key] = entry;
      }
    }
    return merged;
  }

  /// Refresh playback on startup, sign-in, and return from the background.
  Future<bool> hydratePlayback() => _playbackHydration ??= _refreshPlayback()
      .whenComplete(() => _playbackHydration = null);

  Future<bool> _refreshPlayback() async {
    final restored = await _hydrate(includeWatchlist: false);
    if (_enabled &&
        auth.currentUser != null &&
        ((await ResumeStore.forSync()).isNotEmpty ||
            (await ResumeStore.finishedForSync()).isNotEmpty)) {
      scheduleDataSync(watchlistChanged: false);
    }
    return restored;
  }

  Future<void> waitForPlaybackHydration() async {
    final pending = _playbackHydration;
    if (pending == null) return;
    await pending.timeout(const Duration(seconds: 2), onTimeout: () => false);
  }

  /// Pulls the three lists and hydrates the local stores. Called after sign-in.
  Future<bool> hydrateLocal() async {
    final pending = _playbackHydration;
    if (pending != null) await pending;
    final hydration = _hydrate(includeWatchlist: true);
    _playbackHydration = hydration;
    try {
      final restored = await hydration;
      if (_enabled &&
          auth.currentUser != null &&
          ((await ResumeStore.forSync()).isNotEmpty ||
              (await ResumeStore.finishedForSync()).isNotEmpty)) {
        scheduleDataSync(watchlistChanged: false);
      }
      return restored;
    } finally {
      if (identical(_playbackHydration, hydration)) _playbackHydration = null;
    }
  }

  Future<bool> _hydrate({required bool includeWatchlist}) async {
    if (!await init()) return false;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    try {
      final snap = await _doc(uid).get();
      final data = snap.data();
      if (data == null || auth.currentUser?.uid != uid) return false;

      if (includeWatchlist) {
        for (final json in _playbackRows(data['watchlist'])) {
          if (auth.currentUser?.uid != uid) return false;
          await WatchlistStore.restore(json);
        }
      }

      for (final raw in _playbackRows(data['finished'])) {
        if (auth.currentUser?.uid != uid) return false;
        await ResumeStore.restoreFinished(raw);
      }

      for (final raw in _playbackRows(data['resume'])) {
        if (auth.currentUser?.uid != uid) return false;
        await ResumeStore.restore(raw);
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
}
