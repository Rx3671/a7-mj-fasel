import 'dart:async';
import 'dart:convert' show jsonEncode, utf8;
import 'dart:math' show Random;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart' as sha;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart'
    show FirebaseAuthPlatform;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart'
    show
        debugPrint,
        defaultTargetPlatform,
        kIsWeb,
        TargetPlatform,
        visibleForTesting;

import 'package:fasel_plus/firebase_options.dart';
import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/last_sync_stamp.dart';
import 'package:fasel_plus/services/playback_sync_policy.dart';
import 'package:fasel_plus/services/playback_sync_queue.dart';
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
/// Every operation is guarded: when Firebase is unreachable or misconfigured,
/// the service stays `disabled` and the app keeps working locally. On Windows,
/// Firebase Auth's native event channels are disabled as a temporary workaround
/// for an upstream thread-affinity bug; imperative Auth calls remain enabled.
/// Consequently, authStateChanges(), idTokenChanges(), and userChanges() do not
/// emit updates on Windows.
///
/// Firebase Auth manages the cloud credential. Profile/data documents never
/// contain a password or password hash.
class CloudAccount {
  CloudAccount._();

  /// Allows tests to substitute an in-memory cloud without Firebase channels.
  CloudAccount.forTesting();

  static CloudAccount instance = CloudAccount._();

  bool _enabled = false;
  Future<bool>? _initialization;
  Timer? _syncTimer;
  Future<bool>? _playbackHydration;
  int _watchlistRevision = 0;
  int _syncedWatchlistRevision = 0;

  /// One transaction at a time; a second pass is remembered, not stacked.
  bool _syncInFlight = false;
  bool _syncAgain = false;
  bool _identitySwitching = false;
  int _identityRevision = 0;
  Completer<void>? _syncCompletion;

  /// Consecutive failed cloud writes, used to back off instead of retrying every
  /// minute while the device is offline.
  int _syncFailures = 0;

  /// Hidden operator mode: write locally only, no Firebase traffic.
  bool _localMode = false;

  /// Wall-clock record of the last completed sync, persisted per account so
  /// page entries inside the refresh gap reuse local data without a read.
  @visibleForTesting
  LastSyncStamp lastSyncStamp = FileLastSyncStamp();

  void setLocalMode(bool enabled) {
    _localMode = enabled;
    if (enabled) {
      _syncTimer?.cancel();
      _syncTimer = null;
    }
  }

  /// Called when the local account changes.
  ///
  /// Volatile sync state is dropped: a cached hydration would otherwise answer
  /// for the previous account, and a pending revision could suppress the next
  /// account's upload. Durable local queues stay in their account namespace.
  void onIdentityChanged() {
    _identityRevision++;
    _identitySwitching = false;
    _playbackHydration = null;
    _watchlistRevision = 0;
    _syncedWatchlistRevision = 0;
    _lastCloudSyncAt = null;
    _syncFailures = 0;
    _syncAgain = false;
    _syncTimer?.cancel();
    _syncTimer = null;
    debugPrint('[Cloud] identity changed: per-account sync state reset');
  }

  /// Pauses cloud data work before Firebase changes its current user.
  Future<void> prepareForIdentityChange() async {
    _identitySwitching = true;
    _syncTimer?.cancel();
    _syncTimer = null;
    _syncAgain = false;
    await _syncCompletion?.future;
    final hydration = _playbackHydration;
    if (hydration != null) await hydration;
    await ResumeStore.flushPendingWrites();
    await WatchlistStore.flushPendingWrites();
    await PlaybackSyncQueue.instance.flush();
  }

  /// Re-enables work when authentication failed before the identity changed.
  void resumeAfterFailedIdentityChange() {
    _identitySwitching = false;
    scheduleDataSync(watchlistChanged: false);
  }

  bool _matchesLocalOwner(String? email) {
    final owner = AccountDataScope.owner?.trim().toLowerCase();
    final normalizedEmail = email?.trim().toLowerCase();
    return owner != null && normalizedEmail != null && owner == normalizedEmail;
  }

  DateTime? _lastCloudSyncAt;

  FirebaseAuth get auth => FirebaseAuth.instance;
  FirebaseFirestore get firestore => FirebaseFirestore.instance;

  /// True once Firebase initialised successfully on this platform.
  bool get enabled => _enabled;

  /// True when an operator has explicitly paused all cloud writes.
  bool get localMode => _localMode;

  /// Initialises Firebase. Safe to call repeatedly; false when Firebase is
  /// unavailable or misconfigured.
  Future<bool> init() => _initialization ??= _initialize();

  /// Keep Windows Firestore's native index backfiller off disk. Other platforms
  /// retain their existing offline persistence and cloud sync behavior.
  @visibleForTesting
  static Settings? firestoreSettingsForPlatform({
    bool? isWeb,
    TargetPlatform? platform,
  }) =>
      !(isWeb ?? kIsWeb) &&
          (platform ?? defaultTargetPlatform) == TargetPlatform.windows
      ? const Settings(persistenceEnabled: false)
      : null;

  /// Configures the Windows Auth-event workaround before Auth is first used.
  static void configureAuthThreadingWorkaround({
    bool? isWeb,
    TargetPlatform? platform,
  }) {
    FirebaseAuthPlatform.disableAuthEventChannelsOnWindows =
        !(isWeb ?? kIsWeb) &&
        (platform ?? defaultTargetPlatform) == TargetPlatform.windows;
  }

  Future<bool> _initialize() async {
    try {
      // Firebase Auth 5.7.0 may send native EventChannel callbacks from a
      // Windows Firebase worker thread. Ensure the workaround is active before
      // any Auth delegate is created; imperative Auth APIs remain available.
      configureAuthThreadingWorkaround();
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
      final firestoreSettings = firestoreSettingsForPlatform();
      if (firestoreSettings != null) {
        // Set before the first collection/read so the native client never
        // starts with disk-backed index backfill on Windows.
        FirebaseFirestore.instance.settings = firestoreSettings;
      }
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
        // Keep the native SDK's explanation: `unknown-error` is too broad to
        // diagnose Windows configuration/network failures by code alone.
        debugPrint(
          '[Cloud] sign-in failed (${e.code}): '
          '${e.message ?? 'no message from Firebase'}',
        );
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
      await publishDevice(email: email, name: '');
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

  /// Name and avatar the user chose, mirrored in the user document.
  ///
  /// Sign-in uses this to restore a profile after a reinstall or a cleared
  /// local store instead of falling back to an e-mail-derived name and no
  /// avatar.
  Future<({String name, String avatar})?> fetchProfile() async {
    if (!await init()) return null;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    try {
      final data = (await _doc(uid).get()).data();
      if (data == null || auth.currentUser?.uid != uid) return null;
      return (
        name: data['name']?.toString() ?? '',
        avatar: data['avatar']?.toString() ?? '',
      );
    } catch (e) {
      debugPrint('[Cloud] profile read failed: $e');
      return null;
    }
  }

  Future<void> pushProfile({
    required String name,
    required String avatarUrl,
  }) async {
    final owner = AccountDataScope.owner;
    final revision = _identityRevision;
    if (_identitySwitching || !await init()) return;
    final user = FirebaseAuth.instance.currentUser;
    if (owner != AccountDataScope.owner ||
        revision != _identityRevision ||
        user == null ||
        !_matchesLocalOwner(user.email)) {
      return;
    }
    final uid = user.uid;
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

  /// Confirms the active viewer's password without creating/switching users.
  Future<bool> verifyPassword(String password) async {
    if (_identitySwitching || !await init()) return false;
    final user = auth.currentUser;
    final revision = _identityRevision;
    final email = user?.email;
    if (user == null || email == null || !_matchesLocalOwner(email)) {
      return false;
    }
    try {
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: email, password: password),
      );
      return !_identitySwitching &&
          revision == _identityRevision &&
          auth.currentUser?.uid == user.uid &&
          _matchesLocalOwner(auth.currentUser?.email);
    } catch (_) {
      return false;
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
    if (oldEmail == null || oldEmail.isEmpty) {
      return 'تعذّر تحديد البريد الحالي';
    }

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

  /// Publishes this device so the admin page can list and manage its data.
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

  Future<void> signOut({bool releaseSession = true}) async {
    await prepareForIdentityChange();
    if (!_enabled) {
      onIdentityChanged();
      return;
    }
    _syncTimer?.cancel();
    _lastCloudSyncAt = null;
    _syncFailures = 0;
    _syncedWatchlistRevision = _watchlistRevision;
    final user = FirebaseAuth.instance.currentUser;
    final subscription = SubscriptionAccess();
    try {
      if (releaseSession) {
        await subscription.endSession(user);
      } else {
        await subscription.forgetSession(user);
      }
      await FirebaseAuth.instance.signOut();
    } catch (e) {
      debugPrint('[Cloud] sign-out failed: $e');
    } finally {
      subscription.close();
      onIdentityChanged();
    }
  }

  Future<bool> remove() async {
    if (!await init()) return false;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return true;
    try {
      final deviceDocs = await firestore
          .collection('devices')
          .where('ownerUid', isEqualTo: user.uid)
          .get();
      for (var start = 0; start < deviceDocs.docs.length; start += 400) {
        final batch = firestore.batch();
        final end = start + 400 < deviceDocs.docs.length
            ? start + 400
            : deviceDocs.docs.length;
        for (final document in deviceDocs.docs.sublist(start, end)) {
          batch.delete(document.reference);
        }
        await batch.commit();
      }
      await _doc(user.uid).delete();
      await user.delete();
      return true;
    } on FirebaseAuthException catch (error) {
      debugPrint('[Cloud] account removal failed (${error.code})');
      return false;
    } catch (_) {
      debugPrint('[Cloud] account removal failed');
      return false;
    }
  }

  // ──────────────────────────────────────────────────────────────────────────
  // DATA SYNC (single document, event driven)
  // ──────────────────────────────────────────────────────────────────────────

  /// A burst of local changes (a pause right before leaving the player) folds
  /// into one cloud write.
  static const Duration _debounce = Duration(seconds: 4);

  /// Schedules a cloud write that folds the three local stores into the one
  /// user document. Rapid changes collapse into one write.
  void scheduleDataSync({bool watchlistChanged = true}) {
    if (_identitySwitching) return;
    if (watchlistChanged) _watchlistRevision++;
    if (!_enabled && _initialization == null) {
      unawaited(
        init().then((ok) {
          if (ok) scheduleDataSync(watchlistChanged: false);
        }),
      );
      return;
    }
    if (!_enabled) return;
    final user = auth.currentUser;
    if (user == null || !_matchesLocalOwner(user.email)) return;
    // Hidden local-only mode: the stores keep saving; Firebase stays untouched.
    if (_localMode) return;
    _syncTimer?.cancel();
    _syncTimer = Timer(_debounce, () {
      unawaited(syncNow());
    });
  }

  /// Writes immediately, bypassing the debounce and the normal gap.
  ///
  /// Called when playback really stops (leaving the player, backgrounding, the
  /// end of an episode) so the final position reaches the cloud even when the
  /// app is suspended before the debounce fires.
  Future<void> flushNow() {
    _syncTimer?.cancel();
    _syncTimer = null;
    return syncNow(force: true);
  }

  /// Uploads the queued playback time after a playback event.
  ///
  /// Costs nothing while the local queue is empty (a title under five minutes
  /// never reaches the queue) and at most one read plus one write otherwise.
  /// [force] is for events where playback really ended; a plain pause uses the
  /// normal coalescing gap.
  Future<void> requestPlaybackSync({bool force = false}) async {
    if (_identitySwitching || !await init()) return;
    final user = auth.currentUser;
    if (user == null || !_matchesLocalOwner(user.email)) return;
    if (!await PlaybackSyncQueue.instance.hasPending) return;
    if (force) return flushNow();
    scheduleDataSync(watchlistChanged: false);
  }

  /// Leaves local-only mode and uploads the newer local copy.
  ///
  /// Every local playback record is queued, the watchlist revision is bumped,
  /// and the normal transaction merges by `updatedAt`; the newer side wins, so
  /// data written while offline/local-only reaches Firebase without rolling back
  /// anything fresher in the cloud.
  Future<void> reconcileLocalToCloud() async {
    if (_identitySwitching || !await init()) return;
    final user = auth.currentUser;
    if (user == null || !_matchesLocalOwner(user.email)) return;
    final revision = _identityRevision;
    final owner = AccountDataScope.owner;
    final queue = PlaybackSyncQueue.instance;
    setLocalMode(false);
    // Pull the remote copy first so the upload is a union, not a replacement:
    // items added on another device are merged into the local store before the
    // write, and playback records still resolve newest-wins by `updatedAt`.
    try {
      await hydrateLocal(force: true);
    } catch (e) {
      debugPrint('[Cloud] reconcile pull failed: $e');
    }
    final items =
        <({String kind, String entryKey, Map<String, dynamic> entry})>[];
    for (final entry in await ResumeStore.forSync()) {
      items.add((
        kind: PlaybackSyncQueue.kindResume,
        entryKey: entry.key,
        entry: entry.toJson(),
      ));
    }
    for (final entry in await ResumeStore.finishedForSync()) {
      items.add((
        kind: PlaybackSyncQueue.kindFinished,
        entryKey: entry.key,
        entry: entry.toJson(),
      ));
    }
    if (_identitySwitching ||
        _identityRevision != revision ||
        AccountDataScope.owner != owner ||
        auth.currentUser?.uid != user.uid) {
      return;
    }
    await queue.putAll(items);
    if (_identityRevision != revision || _identitySwitching) return;
    _watchlistRevision++;
    await syncNow(force: true);
    debugPrint('[Cloud] reconciled local data after local-only mode');
  }

  static const String _kSyncFingerprintPrefix = 'cloud_sync_fingerprint_v1_';

  /// Fingerprint of everything the manual "sync with account" action uploads:
  /// the watchlist and both playback lists, exactly as the transaction reads them.
  Future<String> _localFingerprint() async {
    final resume = await ResumeStore.forSync();
    final finished = await ResumeStore.finishedForSync();
    final watchlist = await WatchlistStore.rawItems();
    return _fingerprint(resume, finished, watchlist);
  }

  String _fingerprint(
    List<ResumeEntry> resume,
    List<ResumeEntry> finished,
    List<Map<String, dynamic>> watchlist,
  ) {
    final payload = jsonEncode({
      'resume': [for (final entry in resume) entry.toJson()],
      'finished': [for (final entry in finished) entry.toJson()],
      'watchlist': watchlist,
    });
    return sha.sha256.convert(utf8.encode(payload)).toString();
  }

  /// True when the local data differs from the last successful upload for this
  /// account. Drives the manual sync action, so pressing it twice without new
  /// data does not upload the same document again.
  Future<bool> hasUnsyncedLocalChanges() async {
    if (!await init()) return true;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || !_matchesLocalOwner(user.email)) return true;
    final uid = user.uid;
    final prefs = await SharedPreferences.getInstance();
    final last = prefs.getString('$_kSyncFingerprintPrefix$uid');
    if (last == null) return true;
    try {
      return last != await _localFingerprint();
    } catch (e) {
      debugPrint('[Cloud] fingerprint read failed: $e');
      return true;
    }
  }

  static const _kLastSuccessfulSync = 'cloud_last_successful_sync_v1';

  /// Last completed data sync for the selected viewer, not the shared transport.
  Future<DateTime?> lastSuccessfulSyncAt() async {
    final key = AccountDataScope.key(_kLastSuccessfulSync);
    final prefs = await SharedPreferences.getInstance();
    return DateTime.tryParse(prefs.getString(key) ?? '');
  }

  Future<void> _rememberSyncedFingerprint(
    String uid,
    String fingerprint,
  ) async {
    try {
      final key = AccountDataScope.key(_kLastSuccessfulSync);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_kSyncFingerprintPrefix$uid', fingerprint);
      await prefs.setString(key, DateTime.now().toUtc().toIso8601String());
    } catch (e) {
      debugPrint('[Cloud] fingerprint write failed: $e');
    }
  }

  /// Safety net for a very long continuous play: refresh the cloud copy at most
  /// once per [PlaybackSyncPolicy.checkpoint]. Local storage already has the
  /// exact position, so this only keeps other devices close.
  Future<void> requestPlaybackCheckpoint() async {
    final last = _lastCloudSyncAt;
    if (last != null &&
        DateTime.now().difference(last) < PlaybackSyncPolicy.checkpoint) {
      return;
    }
    await requestPlaybackSync();
  }

  /// Reads the local stores and writes them into `users/{uid}` in one shot.
  ///
  /// The read+write pair is only spent when something actually changed: a queue
  /// entry is waiting or the watchlist was edited. A foreground, a re-render or
  /// a hydration that restored the same data costs nothing.
  Future<void> syncNow({bool force = false}) async {
    if (_identitySwitching || !await init()) return;
    // Local-only mode never spends a Firebase read or write.
    if (_localMode) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || !_matchesLocalOwner(user.email)) return;
    final uid = user.uid;
    final dataOwner = AccountDataScope.owner;
    final identityRevision = _identityRevision;

    // One transaction at a time: stacking them only spends reads and loses the
    // last-writer race.
    if (_syncInFlight) {
      _syncAgain = true;
      return;
    }

    final lastWrite = _lastCloudSyncAt;
    if (lastWrite != null) {
      final wait = PlaybackSyncPolicy.waitBeforeWrite(
        sinceLastWrite: DateTime.now().difference(lastWrite),
        forced: force,
      );
      if (wait != null) {
        _syncTimer?.cancel();
        _syncTimer = Timer(wait, () => unawaited(syncNow(force: force)));
        return;
      }
    }

    final watchlistRevision = _watchlistRevision;
    final watchlistChanged = watchlistRevision != _syncedWatchlistRevision;
    final hasQueued = await PlaybackSyncQueue.instance.hasPending;
    if (_identitySwitching ||
        _identityRevision != identityRevision ||
        AccountDataScope.owner != dataOwner ||
        !_matchesLocalOwner(auth.currentUser?.email)) {
      return;
    }
    if (!watchlistChanged && !hasQueued) {
      _syncTimer?.cancel();
      return;
    }

    // Captured *before* the stores are read: every entry with a sequence up to
    // this one is already persisted, so it is included in the write below and
    // may be cleared afterwards. A save that lands later keeps a higher
    // sequence and stays queued for the next write.
    final pendingSeq = await PlaybackSyncQueue.instance.seq;
    if (_identitySwitching ||
        _identityRevision != identityRevision ||
        AccountDataScope.owner != dataOwner ||
        !_matchesLocalOwner(auth.currentUser?.email)) {
      return;
    }

    // Queue reads above can yield; another caller may have acquired the sync
    // slot while they were pending.
    if (_syncInFlight) {
      _syncAgain = true;
      return;
    }
    _syncInFlight = true;
    _syncAgain = false;
    final syncCompletion = Completer<void>();
    _syncCompletion = syncCompletion;
    // Records the attempt, not only the success: the gaps above must also space
    // out retries when the device is offline.
    _lastCloudSyncAt = DateTime.now();
    try {
      final resume = await ResumeStore.forSync();
      final finished = await ResumeStore.finishedForSync();
      final localWatchlist = await WatchlistStore.rawItems();
      final watchlist = watchlistChanged ? localWatchlist : null;
      final uploadedFingerprint = _fingerprint(
        resume,
        finished,
        localWatchlist,
      );
      if (_identitySwitching ||
          _identityRevision != identityRevision ||
          AccountDataScope.owner != dataOwner ||
          auth.currentUser?.uid != uid ||
          !_matchesLocalOwner(auth.currentUser?.email)) {
        return;
      }
      final doc = _doc(uid);
      var wrote = false;
      var playbackInSync = false;
      await firestore.runTransaction((transaction) async {
        final data = (await transaction.get(doc)).data();
        if (_identitySwitching ||
            _identityRevision != identityRevision ||
            AccountDataScope.owner != dataOwner ||
            auth.currentUser?.uid != uid ||
            !_matchesLocalOwner(auth.currentUser?.email)) {
          return;
        }
        final remoteResume = _playbackRows(data?['resume']).toList();
        final remoteFinished = _playbackRows(data?['finished']).toList();
        final resumeClearAt = await _cloudClearAt(_kCloudResumeClearedAt);
        final finishedClearAt = await _cloudClearAt(_kCloudFinishedClearedAt);
        final cloudResume = resume
            .where(
              (entry) =>
                  resumeClearAt == null ||
                  entry.updatedAt.toUtc().isAfter(resumeClearAt),
            )
            .toList();
        final cloudFinished = finished
            .where(
              (entry) =>
                  finishedClearAt == null ||
                  entry.updatedAt.toUtc().isAfter(finishedClearAt),
            )
            .toList();
        final mergedResume = _mergePlayback(
          remoteResume,
          cloudResume,
          retention: _cloudResumeRetention,
        );
        final mergedFinished = _mergePlayback(remoteFinished, cloudFinished);
        for (final entry in mergedFinished.values) {
          final progress = mergedResume[entry.key];
          if (!entry.isFinishedRemoval &&
              progress != null &&
              !progress.updatedAt.isAfter(entry.updatedAt)) {
            mergedResume.remove(entry.key);
          }
        }
        final nextResume = mergedResume.values.map((e) => e.toJson()).toList();
        final nextFinished = mergedFinished.values
            .map((e) => e.toJson())
            .toList();
        final resumeChanged = !_samePlaybackRows(nextResume, remoteResume);
        final finishedChanged = !_samePlaybackRows(
          nextFinished,
          remoteFinished,
        );
        playbackInSync = !resumeChanged && !finishedChanged;
        final writeWatchlist =
            watchlist != null && watchlistRevision == _watchlistRevision;
        if (playbackInSync && !writeWatchlist) return;
        transaction.set(doc, {
          if (writeWatchlist) 'watchlist': watchlist,
          if (resumeChanged) 'resume': nextResume,
          if (finishedChanged) 'finished': nextFinished,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        wrote = true;
      });
      if (_identitySwitching ||
          _identityRevision != identityRevision ||
          AccountDataScope.owner != dataOwner ||
          auth.currentUser?.uid != uid ||
          !_matchesLocalOwner(auth.currentUser?.email)) {
        return;
      }
      if (wrote || playbackInSync) {
        // Clear exactly what the cloud accepted (or already had). An entry
        // queued while the transaction ran stays pending for the next write.
        await PlaybackSyncQueue.instance.clearUpTo(pendingSeq);
      }
      if (watchlistRevision == _watchlistRevision) {
        _syncedWatchlistRevision = watchlistRevision;
      }
      await _rememberSyncedFingerprint(uid, uploadedFingerprint);
      // The transaction read the fresh remote copy and merged ours: this also
      // counts as a completed sync for the pull gate.
      await lastSyncStamp.markSynced();
      _syncFailures = 0;
      debugPrint(
        '[Cloud] synced watchlist=${watchlist?.length ?? 0} '
        'resume=${resume.length} finished=${finished.length} wrote=$wrote',
      );
    } catch (e) {
      _syncFailures++;
      debugPrint('[Cloud] data mirror failed ($_syncFailures): $e');
      if (!_identitySwitching &&
          _identityRevision == identityRevision &&
          AccountDataScope.owner == dataOwner &&
          auth.currentUser?.uid == uid &&
          _matchesLocalOwner(auth.currentUser?.email) &&
          !(_syncTimer?.isActive ?? false)) {
        _syncTimer = Timer(_retryDelay(_syncFailures), () {
          unawaited(syncNow(force: true));
        });
      }
    } finally {
      _syncInFlight = false;
      if (identical(_syncCompletion, syncCompletion)) {
        _syncCompletion = null;
      }
      if (!syncCompletion.isCompleted) syncCompletion.complete();
      if (_syncAgain && !_identitySwitching) {
        _syncAgain = false;
        unawaited(syncNow(force: true));
      }
    }
  }

  /// Removes selected playback lists from the cloud document. Local records are
  /// kept; timestamp markers prevent an older local copy from being uploaded
  /// again, while new playback created after the clear can still sync normally.
  Future<void> clearPlayback({
    required bool resume,
    required bool finished,
  }) async {
    if (!resume && !finished) return;
    if (!_enabled) throw StateError('Cloud storage is unavailable');
    final user = auth.currentUser;
    if (user == null || !_matchesLocalOwner(user.email)) {
      throw StateError('No active cloud account');
    }
    final owner = AccountDataScope.owner;
    if (owner == null) throw StateError('No active local account');
    final uid = user.uid;
    final doc = _doc(uid);
    await firestore.runTransaction((transaction) async {
      final snapshot = await transaction.get(doc);
      final update = <String, Object?>{
        'updatedAt': FieldValue.serverTimestamp(),
        if (resume) 'resume': const <Map<String, dynamic>>[],
        if (finished) 'finished': const <Map<String, dynamic>>[],
      };
      transaction.set(doc, update, SetOptions(merge: true));
      if (!snapshot.exists) {
        debugPrint('[Cloud] created playback-clear document for $owner');
      }
    });
    final clearedAt = DateTime.now().toUtc().toIso8601String();
    final prefs = await SharedPreferences.getInstance();
    if (resume) {
      await prefs.setString(
        AccountDataScope.key(_kCloudResumeClearedAt),
        clearedAt,
      );
    }
    if (finished) {
      await prefs.setString(
        AccountDataScope.key(_kCloudFinishedClearedAt),
        clearedAt,
      );
    }
    debugPrint('[Cloud] cleared playback resume=$resume finished=$finished');
  }

  Future<DateTime?> _cloudClearAt(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(AccountDataScope.key(key));
    return raw == null ? null : DateTime.tryParse(raw)?.toUtc();
  }

  Future<bool> _pruneExpiredCloudResume(
    DocumentReference<Map<String, dynamic>> doc,
  ) async {
    final cutoff = DateTime.now().toUtc().subtract(_cloudResumeRetention);
    return firestore.runTransaction<bool>((transaction) async {
      final snapshot = await transaction.get(doc);
      final data = snapshot.data();
      final rows = _playbackRows(data?['resume']).toList();
      if (rows.isEmpty) return false;
      final kept = rows.where((row) {
        final entry = ResumeEntry.fromJson(row);
        return entry != null && !entry.updatedAt.toUtc().isBefore(cutoff);
      }).toList();
      if (kept.length == rows.length) return false;
      transaction.set(doc, {
        'resume': kept,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      debugPrint(
        '[Cloud] pruned ${rows.length - kept.length} continue-watching rows',
      );
      return true;
    });
  }

  /// Offline devices back off instead of retrying every minute forever.
  static Duration _retryDelay(int failures) {
    const steps = [
      Duration(seconds: 60),
      Duration(minutes: 2),
      Duration(minutes: 5),
      Duration(minutes: 10),
    ];
    final index = failures <= steps.length ? failures - 1 : steps.length - 1;
    return steps[index];
  }

  static Iterable<Map<String, dynamic>> _playbackRows(Object? rows) sync* {
    if (rows is! List) return;
    for (final raw in rows) {
      if (raw is Map) yield Map<String, dynamic>.from(raw);
    }
  }

  static const Duration _cloudResumeRetention = Duration(days: 35);
  static const String _kCloudResumeClearedAt = 'cloud_resume_cleared_at';
  static const String _kCloudFinishedClearedAt = 'cloud_finished_cleared_at';

  static Map<String, ResumeEntry> _mergePlayback(
    Object? remote,
    List<ResumeEntry> local, {
    Duration? retention,
  }) {
    final merged = <String, ResumeEntry>{};
    final cutoff = retention == null
        ? null
        : DateTime.now().toUtc().subtract(retention);
    for (final entry in [
      ..._playbackRows(remote).map(ResumeEntry.fromJson).nonNulls,
      ...local,
    ]) {
      if (cutoff != null && entry.updatedAt.toUtc().isBefore(cutoff)) {
        continue;
      }
      final existing = merged[entry.key];
      if (existing == null || entry.updatedAt.isAfter(existing.updatedAt)) {
        merged[entry.key] = entry;
      }
    }
    return merged;
  }

  /// Order-insensitive comparison of the stored playback lists.
  ///
  /// Parsed entries are compared, so unknown fields from a different build and
  /// a re-ordered merge do not cost a write; only changed data does.
  static bool _samePlaybackRows(
    List<Map<String, dynamic>> next,
    List<Map<String, dynamic>> remote,
  ) {
    if (next.length != remote.length) return false;
    final signatures = <String, String>{};
    for (final row in remote) {
      final entry = ResumeEntry.fromJson(row);
      if (entry == null) return false;
      signatures[entry.key] = _rowSignature(entry);
    }
    for (final row in next) {
      final entry = ResumeEntry.fromJson(row);
      if (entry == null) return false;
      if (signatures.remove(entry.key) != _rowSignature(entry)) return false;
    }
    return signatures.isEmpty;
  }

  static String _rowSignature(ResumeEntry entry) {
    final json = entry.toJson();
    final keys = json.keys.toList()..sort();
    return jsonEncode({for (final key in keys) key: json[key]});
  }

  /// Refresh playback on startup, sign-in, and return from the background.
  ///
  /// Automatic entries (startup, background-resume) honour the last-sync gate;
  /// [force] is for explicit refreshes like pull-to-refresh.
  Future<bool> hydratePlayback({bool force = false}) =>
      _playbackHydration ??= _refreshPlayback(
        forced: force,
      ).whenComplete(() => _playbackHydration = null);

  Future<bool> _refreshPlayback({bool forced = false}) async {
    final restored = await _hydrate(includeWatchlist: false, force: forced);
    await _seedPlaybackQueueOnce();
    if (_enabled &&
        auth.currentUser != null &&
        await PlaybackSyncQueue.instance.hasPending) {
      scheduleDataSync(watchlistChanged: false);
    }
    return restored;
  }

  /// Pref that records the one-time seed of the upload queue.
  ///
  /// Installs that predate [PlaybackSyncQueue] have positions in the local
  /// store but nothing queued; without this seed their progress would only
  /// reach the cloud after the next watched title.
  static const String _kQueueSeeded = 'playback_queue_seeded_v1';

  Future<void> _seedPlaybackQueueOnce() async {
    final user = auth.currentUser;
    if (_identitySwitching ||
        !_enabled ||
        user == null ||
        !_matchesLocalOwner(user.email)) {
      return;
    }
    final seededKey = AccountDataScope.key(_kQueueSeeded);
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(seededKey) == true) return;

    final floor = PlaybackSyncPolicy.watchedFloor.inMilliseconds;
    final items =
        <({String kind, String entryKey, Map<String, dynamic> entry})>[];
    for (final entry in await ResumeStore.forSync()) {
      // Removal markers (position 0) are explicit user actions and always sync;
      // a progress record only matters past the five-minute floor.
      if (entry.positionMs != 0 && entry.positionMs < floor) continue;
      items.add((
        kind: PlaybackSyncQueue.kindResume,
        entryKey: entry.key,
        entry: entry.toJson(),
      ));
    }
    for (final entry in await ResumeStore.finishedForSync()) {
      items.add((
        kind: PlaybackSyncQueue.kindFinished,
        entryKey: entry.key,
        entry: entry.toJson(),
      ));
    }
    await PlaybackSyncQueue.instance.putAll(items);
    await prefs.setBool(seededKey, true);
    debugPrint('[Cloud] seeded playback queue with ${items.length} entries');
  }

  Future<void> waitForPlaybackHydration() async {
    final pending = _playbackHydration;
    if (pending == null) return;
    await pending.timeout(const Duration(seconds: 2), onTimeout: () => false);
  }

  /// Pulls the three lists and hydrates the local stores. Called after sign-in.
  ///
  /// Unless [force] is set, an entry within [DataRefreshPolicy.minPullGap] of
  /// the last completed sync reuses the local stores and reads nothing.
  Future<bool> hydrateLocal({bool force = false}) async {
    final pending = _playbackHydration;
    if (pending != null) await pending;
    final hydration = _hydrate(includeWatchlist: true, force: force);
    _playbackHydration = hydration;
    try {
      final restored = await hydration;
      await _seedPlaybackQueueOnce();
      if (_enabled &&
          auth.currentUser != null &&
          await PlaybackSyncQueue.instance.hasPending) {
        scheduleDataSync(watchlistChanged: false);
      }
      return restored;
    } finally {
      if (identical(_playbackHydration, hydration)) _playbackHydration = null;
    }
  }

  Future<bool> _hydrate({
    required bool includeWatchlist,
    bool force = false,
  }) async {
    if (_identitySwitching || !await init()) return false;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || !_matchesLocalOwner(user.email)) return false;
    final uid = user.uid;
    final dataOwner = AccountDataScope.owner;
    final identityRevision = _identityRevision;

    // The last-sync gate: a pull this soon after a completed sync buys
    // nothing (this device already holds that data), so keep the local copy.
    // A failed stamp read reports null, which lets the pull through.
    if (!force) {
      final lastSync = await lastSyncStamp.lastSyncAt();
      if (DataRefreshPolicy.shouldSkipPull(
        lastSync: lastSync,
        now: DateTime.now(),
        forced: false,
      )) {
        debugPrint(
          '[Cloud] pull skipped: last sync '
          '${DateTime.now().difference(lastSync!).inMinutes} min ago',
        );
        return true;
      }
    }

    try {
      final doc = _doc(uid);
      final snap = await doc.get();
      var data = snap.data();
      if (data == null ||
          _identitySwitching ||
          _identityRevision != identityRevision ||
          AccountDataScope.owner != dataOwner ||
          auth.currentUser?.uid != uid ||
          !_matchesLocalOwner(auth.currentUser?.email)) {
        return false;
      }

      // Cloud-only retention: old continue-watching rows are removed from
      // Firestore even when this device has no local changes to upload.
      final cloudPruned = await _pruneExpiredCloudResume(doc);
      if (cloudPruned) data = (await doc.get()).data();
      if (data == null) return false;

      if (includeWatchlist) {
        for (final json in _playbackRows(data['watchlist'])) {
          if (_identitySwitching ||
              _identityRevision != identityRevision ||
              AccountDataScope.owner != dataOwner ||
              auth.currentUser?.uid != uid) {
            return false;
          }
          await WatchlistStore.restore(json);
        }
      }

      for (final raw in _playbackRows(data['finished'])) {
        if (_identitySwitching ||
            _identityRevision != identityRevision ||
            AccountDataScope.owner != dataOwner ||
            auth.currentUser?.uid != uid) {
          return false;
        }
        await ResumeStore.restoreFinished(raw);
      }

      for (final raw in _playbackRows(data['resume'])) {
        if (_identitySwitching ||
            _identityRevision != identityRevision ||
            AccountDataScope.owner != dataOwner ||
            auth.currentUser?.uid != uid) {
          return false;
        }
        await ResumeStore.restore(raw);
      }
      // The pull completed with a readable cloud copy: record it so the next
      // page entry inside the gap stays local.
      await lastSyncStamp.markSynced();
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
