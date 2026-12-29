import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/download_manager.dart';
import 'package:fasel_plus/services/local_backup_service.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/episode_reminder_service.dart';
import 'package:fasel_plus/services/playback_sync_queue.dart';
import 'package:fasel_plus/services/resume_store.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/watchlist_store.dart';

/// A local user account.
///
/// Fully separate from the silent service account: this is the identity the
/// app shows and gates on, it never reaches faselplus.ac, and nothing here is
/// tied to the transport account that actually fetches data.
class LocalAccount {
  const LocalAccount({
    required this.email,
    required this.name,
    required this.createdAt,
    this.avatarUrl = '',
    this.activated = true,
  });

  final String email;
  final String name;
  final DateTime createdAt;
  final String avatarUrl;

  /// True once the account has redeemed a subscription code.
  ///
  /// A new sign-up is stored with `activated: false` and cannot open the app
  /// until the activation page succeeds. Accounts written before this flag
  /// existed default to true, so upgrading never locks an existing viewer out.
  final bool activated;

  Map<String, dynamic> toJson() => {
    'email': email,
    'name': name,
    'createdAt': createdAt.toIso8601String(),
    'avatar': avatarUrl,
    'activated': activated,
  };

  static LocalAccount? fromJson(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final email = raw['email']?.toString();
    final name = raw['name']?.toString();
    if (email == null || name == null || email.isEmpty) return null;
    return LocalAccount(
      email: email,
      name: name,
      createdAt:
          DateTime.tryParse(raw['createdAt']?.toString() ?? '') ??
          DateTime.now(),
      avatarUrl: raw['avatar']?.toString() ?? '',
      activated: raw['activated'] as bool? ?? true,
    );
  }
}

/// On-device store for the single local account.
///
/// One local identity at a time; a successful sign-in can replace it.
class LocalAccountStore {
  const LocalAccountStore._();

  static const String _kAccount = 'local_account';
  static const String _kPassword = 'local_account_password';
  static const String _kSignedIn = 'local_account_signed_in';

  /// Holds a PENDING registration between sign-up and activation.
  ///
  /// When subscription codes are enforced the cloud account is NOT created at
  /// sign-up; this record (password included, in the OS keychain) is what lets
  /// the viewer sign back in, change e-mail, or redeem the code later — the
  /// Firebase identity is born only at redemption. It is dropped once the
  /// server accepts a code, so no plain-preferences or leftover secret stays
  /// behind.
  static const FlutterSecureStorage _pendingSecret = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  static String _pendingKey(String email) => 'pending_registration:$email';

  static Future<void> _holdPendingRegistration({
    required String email,
    required String password,
    required String name,
    required String avatarUrl,
    required DateTime createdAt,
  }) => _pendingSecret.write(
    key: _pendingKey(email),
    value: jsonEncode({
      'schemaVersion': 1,
      'password': password,
      'name': name,
      'avatar': avatarUrl,
      'createdAt': createdAt.toIso8601String(),
    }),
  );

  static Future<
    ({String password, String name, String avatarUrl, DateTime createdAt})?
  >
  _pendingRegistration(String email) async {
    try {
      final raw = await _pendingSecret.read(key: _pendingKey(email));
      if (raw == null || raw.isEmpty) return null;
      final map = jsonDecode(raw);
      if (map is! Map<String, dynamic>) return null;
      final password = map['password']?.toString() ?? '';
      if (password.isEmpty) return null;
      return (
        password: password,
        name: map['name']?.toString() ?? '',
        avatarUrl: map['avatar']?.toString() ?? '',
        createdAt:
            DateTime.tryParse(map['createdAt']?.toString() ?? '') ??
            DateTime.now(),
      );
    } catch (e) {
      debugPrint('[LocalAccount] pending registration read failed: $e');
      return null;
    }
  }

  static Future<void> _dropPendingRegistration(String email) =>
      _pendingSecret.delete(key: _pendingKey(email));

  static Future<void> _movePendingRegistration(
    String oldEmail,
    String newEmail,
  ) async {
    final record = await _pendingRegistration(oldEmail);
    if (record == null) return;
    await _holdPendingRegistration(
      email: newEmail,
      password: record.password,
      name: record.name,
      avatarUrl: record.avatarUrl,
      createdAt: record.createdAt,
    );
    await _dropPendingRegistration(oldEmail);
  }

  /// Registers the account, replacing any previous one.
  ///
  /// Returns an error message, or null on success.
  ///
  /// When subscription codes are enforced, this stores only a pending local
  /// registration and keeps its password in secure storage. No Firebase user is
  /// created until a code is submitted; the app stays locked until redemption
  /// succeeds and [markActivated] is called from the activation page.
  static Future<String?> register({
    required String email,
    required String password,
    required String name,
    String avatarUrl = '',
  }) async {
    // Lower-cased to match Firebase Auth, which normalises the address; storing
    // the typed form made the two disagree on sign-in.
    final mail = email.trim().toLowerCase();
    final display = name.trim();

    if (!_emailOk(mail)) return 'البريد الإلكتروني غير صحيح';
    if (password.length < _minPassword) {
      return 'كلمة المرور يجب ألا تقل عن $_minPassword أحرف';
    }
    if (password.length > _maxPassword) {
      return 'كلمة المرور طويلة جداً';
    }
    if (display.length < 2) return 'اسم الملف الشخصي يجب ألا يقل عن حرفين';
    if (display.length > 20) return 'اسم الملف الشخصي يجب ألا يزيد عن 20 حرفاً';

    // A new account may replace the current local identity. Preserve the old
    // account's local namespace before Firebase changes its authenticated user.
    await AccountDataScope.initialize();
    final existingAccount = await current();
    final switchesIdentity =
        existingAccount != null &&
        existingAccount.email.trim().toLowerCase() != mail;
    if (switchesIdentity) {
      await CloudAccount.instance.prepareForIdentityChange();
    }

    final prefs = await SharedPreferences.getInstance();
    final account = LocalAccount(
      email: mail,
      name: display,
      createdAt: DateTime.now(),
      avatarUrl: avatarUrl,
      activated: !SubscriptionAccess.configured,
    );
    // Pending-until-activation: when subscription codes are enforced, this
    // saves only an inactive local record and keeps the password in the OS
    // keychain. The Firebase identity is deferred until the viewer submits a
    // well-formed code on the activation page; app access remains blocked until
    // the subscription server accepts it.
    await prefs.setString(_kAccount, jsonEncode(account.toJson()));
    if (SubscriptionAccess.configured) {
      await _holdPendingRegistration(
        email: mail,
        password: password,
        name: display,
        avatarUrl: avatarUrl,
        createdAt: account.createdAt,
      );
    } else {
      await prefs.setString(_kPassword, base64Encode(utf8.encode(password)));
    }
    await prefs.setBool(_kSignedIn, true);
    await _adoptIdentity(mail);
    if (!SubscriptionAccess.configured) {
      unawaited(
        CloudAccount.instance.register(
          email: mail,
          password: password,
          name: display,
          avatarUrl: avatarUrl,
          createdAt: account.createdAt,
        ),
      );
    }
    debugPrint('[LocalAccount] registered $mail (pending activation)');
    return null;
  }

  /// Creates (or signs into) the Firebase mirror of the pending local account
  /// right before subscription redemption.
  ///
  /// Codes are bound to the Firebase user, so redemption needs a real cloud
  /// session. This is the ONLY place a pending account becomes a cloud
  /// account; [requireNew] is false so a retried activation after a partially
  /// created account signs in instead of colliding.
  static Future<bool> ensureCloudIdentityForPendingAccount() async {
    if (!SubscriptionAccess.configured) return true;
    final account = await current();
    if (account == null) return false;
    final registration = await _pendingRegistration(account.email);
    if (registration == null) {
      // No keychain record means the cloud mirror already exists and only
      // its session must be present (or will be re-established upstream).
      return CloudAccount.instance.auth.currentUser != null;
    }
    return CloudAccount.instance.register(
      email: account.email,
      password: registration.password,
      name: registration.name.isEmpty ? account.name : registration.name,
      avatarUrl: registration.avatarUrl.isEmpty
          ? account.avatarUrl
          : registration.avatarUrl,
      createdAt: registration.createdAt,
      requireNew: false,
    );
  }

  /// Clears the pending-registration record after activation succeeded.
  ///
  /// Only the subscription-gated flow holds a temporary record; the
  /// unconfigured flow keeps its permanent local-password behaviour.
  static Future<void> discardPendingAccountPassword() async {
    if (!SubscriptionAccess.configured) return;
    final account = await current();
    if (account == null) return;
    await _dropPendingRegistration(account.email);
  }

  /// Updates the profile name and avatar of the stored account.
  static Future<String?> updateProfile({
    required String name,
    required String avatarUrl,
  }) async {
    final account = await current();
    if (account == null) return 'لا يوجد حساب';
    final display = name.trim();
    if (display.length < 2) return 'اسم الملف الشخصي يجب ألا يقل عن حرفين';
    if (display.length > 20) return 'اسم الملف الشخصي يجب ألا يزيد عن 20 حرفاً';

    final prefs = await SharedPreferences.getInstance();
    final updated = LocalAccount(
      email: account.email,
      name: display,
      createdAt: account.createdAt,
      avatarUrl: avatarUrl,
      activated: account.activated,
    );
    await prefs.setString(_kAccount, jsonEncode(updated.toJson()));
    unawaited(
      CloudAccount.instance.pushProfile(name: display, avatarUrl: avatarUrl),
    );
    return null;
  }

  /// Checks the credentials and starts the session.
  ///
  /// Returns an error message, or null on success.
  static Future<String?> signIn({
    required String email,
    required String password,
  }) async {
    final normalizedEmail = email.trim().toLowerCase();
    if (SubscriptionAccess.configured) {
      await AccountDataScope.initialize();
      final stored = await current();
      final switchesIdentity = AccountDataScope.owner != normalizedEmail;
      if (switchesIdentity) {
        await CloudAccount.instance.prepareForIdentityChange();
      }
      // Signing into a different address is a different identity: the previous
      // profile must not follow it. Only the same account keeps its local name
      // and avatar.
      final existing =
          stored != null && stored.email.trim().toLowerCase() == normalizedEmail
          ? stored
          : null;

      // Deferred registration: a PENDING account signs in from its local
      // keychain record alone. No cloud account is created and no Firebase
      // call is spent; the cloud identity is born when the viewer redeems a
      // subscription code (ensureCloudIdentityForPendingAccount). This also
      // resurrects a pending sign-up that another sign-up displaced.
      final pendingRegistration = await _pendingRegistration(normalizedEmail);
      if (pendingRegistration != null) {
        if (pendingRegistration.password != password) {
          if (switchesIdentity) {
            CloudAccount.instance.resumeAfterFailedIdentityChange();
          }
          return 'البريد الإلكتروني أو كلمة المرور غير صحيحة';
        }
        final prefs = await SharedPreferences.getInstance();
        final account = LocalAccount(
          email: normalizedEmail,
          name: pendingRegistration.name.trim().isNotEmpty
              ? pendingRegistration.name
              : suggestedName(normalizedEmail),
          createdAt: pendingRegistration.createdAt,
          avatarUrl: pendingRegistration.avatarUrl,
          activated: false,
        );
        await prefs.setString(_kAccount, jsonEncode(account.toJson()));
        await prefs.setBool(_kSignedIn, true);
        await _adoptIdentity(normalizedEmail);
        return null;
      }

      final authenticated = await CloudAccount.instance.signIn(
        normalizedEmail,
        password,
        allowCreate: false,
      );
      if (!authenticated) {
        if (switchesIdentity) {
          CloudAccount.instance.resumeAfterFailedIdentityChange();
        }
        return 'البريد الإلكتروني أو كلمة المرور غير صحيحة، أو تعذّر الاتصال بالخادم.';
      }
      final prefs = await SharedPreferences.getInstance();
      // The profile the viewer chose is mirrored in the cloud document. Use it
      // when the local copy is missing (reinstall, cleared data) instead of
      // resetting the name to the e-mail and dropping the avatar.
      final cloud = await CloudAccount.instance.fetchProfile();
      final keepName = existing?.name.trim().isNotEmpty == true
          ? existing!.name
          : (cloud != null && cloud.name.trim().isNotEmpty
                ? cloud.name
                : suggestedName(normalizedEmail));
      final keepAvatar = existing?.avatarUrl.isNotEmpty == true
          ? existing!.avatarUrl
          : (cloud?.avatar ?? '');
      final account = LocalAccount(
        email: normalizedEmail,
        name: keepName,
        createdAt: existing?.createdAt ?? DateTime.now(),
        avatarUrl: keepAvatar,
        activated: existing?.activated ?? true,
      );
      await prefs.setString(_kAccount, jsonEncode(account.toJson()));
      await prefs.remove(_kPassword);
      await prefs.setBool(_kSignedIn, true);
      await _adoptIdentity(normalizedEmail);
      await CloudAccount.instance.hydrateLocal(force: true);
      return null;
    }
    final account = await current();
    if (account == null) return 'لا يوجد حساب على هذا الجهاز';
    if (account.email.toLowerCase() != email.trim().toLowerCase()) {
      return 'البريد الإلكتروني أو كلمة المرور غير صحيحة';
    }
    final stored = await _password();
    if (stored == null || stored != password) {
      return 'البريد الإلكتروني أو كلمة المرور غير صحيحة';
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSignedIn, true);
    await _adoptIdentity(account.email);
    // Mirror sign-in and pull the cloud lists back into the local stores.
    unawaited(
      CloudAccount.instance.signIn(email.trim(), password).then((ok) {
        if (ok) unawaited(CloudAccount.instance.hydrateLocal(force: true));
      }),
    );
    return null;
  }

  /// Replaces the stored password. The session stays open.
  ///
  /// Verifies the current password locally — no cloud round-trip is spent on a
  /// check Firebase will repeat anyway.
  static Future<String?> changePassword({
    required String newPassword,
    required String currentPassword,
  }) async {
    if (newPassword.length < _minPassword) {
      return 'كلمة المرور يجب ألا تقل عن $_minPassword أحرف';
    }
    if (newPassword.length > _maxPassword) {
      return 'كلمة المرور طويلة جداً';
    }
    final prefs = await SharedPreferences.getInstance();
    if (SubscriptionAccess.configured) {
      // Pending registrations have no cloud password yet; rotate the keychain
      // record only.
      final account = await current();
      final pendingRegistration = account == null
          ? null
          : await _pendingRegistration(account.email);
      if (pendingRegistration != null) {
        if (pendingRegistration.password != currentPassword) {
          return 'كلمة المرور الحالية غير صحيحة';
        }
        await _holdPendingRegistration(
          email: account!.email,
          password: newPassword,
          name: pendingRegistration.name,
          avatarUrl: pendingRegistration.avatarUrl,
          createdAt: pendingRegistration.createdAt,
        );
        return null;
      }
      final updated = await CloudAccount.instance.changePassword(
        newPassword,
        currentPassword: currentPassword,
      );
      if (!updated) {
        return 'تعذّر تغيير كلمة المرور. تحقق من كلمة المرور الحالية.';
      }
      await prefs.remove(_kPassword);
      return null;
    }
    final stored = await _password();
    if (stored == null || stored != currentPassword) {
      return 'كلمة المرور الحالية غير صحيحة';
    }
    await prefs.setString(_kPassword, base64Encode(utf8.encode(newPassword)));
    unawaited(
      CloudAccount.instance.changePassword(
        newPassword,
        currentPassword: currentPassword,
      ),
    );
    return null;
  }

  /// Replaces the stored email, keeping the account and its lists.
  ///
  /// Same account, new address: the lists stay with it (the data-owner key is
  /// moved, not cleared). The cloud changes first — it re-verifies the
  /// password and rejects taken addresses — and the local store follows only
  /// on success, so the two can never disagree.
  static Future<String?> changeEmail({
    required String newEmail,
    required String password,
  }) async {
    final account = await current();
    if (account == null) return 'لا يوجد حساب';
    final mail = newEmail.trim().toLowerCase();
    if (!_emailOk(mail)) return 'البريد الإلكتروني غير صحيح';
    if (account.email.toLowerCase() == mail) return 'هذا هو بريدك الحالي';

    // A pending account has no cloud identity yet: the change is purely
    // local — verify against the keychain record, move the record and the
    // data namespace, and leave Firebase untouched.
    final pendingRegistration = await _pendingRegistration(account.email);
    if (pendingRegistration != null) {
      if (pendingRegistration.password != password) {
        return 'كلمة المرور الحالية غير صحيحة';
      }
      await CloudAccount.instance.prepareForIdentityChange();
      final prefs = await SharedPreferences.getInstance();
      final updated = LocalAccount(
        email: mail,
        name: account.name,
        createdAt: account.createdAt,
        avatarUrl: account.avatarUrl,
        activated: account.activated,
      );
      await prefs.setString(_kAccount, jsonEncode(updated.toJson()));
      await _movePendingRegistration(account.email, mail);
      await DownloadManager.prepareForAccountChange();
      await AccountDataScope.moveOwner(account.email, mail);
      DownloadManager.resumeCurrentAccount();
      PlaybackSyncQueue.resetForAccountChange();
      CloudAccount.instance.onIdentityChanged();
      debugPrint('[LocalAccount] pending email changed to $mail');
      return null;
    }

    if (!SubscriptionAccess.configured) {
      final stored = await _password();
      if (stored == null || stored != password) {
        return 'كلمة المرور الحالية غير صحيحة';
      }
    }

    await CloudAccount.instance.prepareForIdentityChange();
    final error = await CloudAccount.instance.changeEmail(
      newEmail: mail,
      password: password,
    );
    if (error != null) {
      CloudAccount.instance.resumeAfterFailedIdentityChange();
      return error;
    }

    final prefs = await SharedPreferences.getInstance();
    final updated = LocalAccount(
      email: mail,
      name: account.name,
      createdAt: account.createdAt,
      avatarUrl: account.avatarUrl,
      activated: account.activated,
    );
    await prefs.setString(_kAccount, jsonEncode(updated.toJson()));
    await DownloadManager.prepareForAccountChange();
    await AccountDataScope.moveOwner(account.email, mail);
    DownloadManager.resumeCurrentAccount();
    PlaybackSyncQueue.resetForAccountChange();
    CloudAccount.instance.onIdentityChanged();
    // Keep the admin device row showing the new address.
    unawaited(
      CloudAccount.instance.publishDevice(email: mail, name: account.name),
    );
    debugPrint('[LocalAccount] email changed to $mail');
    return null;
  }

  /// Verifies through Firebase for cloud accounts; no local password is kept
  /// for those accounts. Pending registrations verify against their keychain
  /// record, and legacy local-only accounts use their local verifier.
  static Future<bool> verifyPassword(String password) async {
    final account = await current();
    if (account != null) {
      final pendingRegistration = await _pendingRegistration(account.email);
      if (pendingRegistration != null) {
        return pendingRegistration.password == password;
      }
    }
    if (SubscriptionAccess.configured) {
      return CloudAccount.instance.verifyPassword(password);
    }
    final stored = await _password();
    return stored != null && stored == password;
  }

  /// True when the stored account exists but still needs a subscription code.
  ///
  /// Callers route to the activation page instead of the home screen; this is
  /// what stops a sign-up that was abandoned halfway from entering the app.
  static Future<bool> needsActivation() async {
    final account = await current();
    return account != null && !account.activated;
  }

  /// Marks the account as activated after the server accepted a code.
  static Future<void> markActivated() async {
    final account = await current();
    if (account == null || account.activated) return;
    final prefs = await SharedPreferences.getInstance();
    final updated = LocalAccount(
      email: account.email,
      name: account.name,
      createdAt: account.createdAt,
      avatarUrl: account.avatarUrl,
      activated: true,
    );
    await prefs.setString(_kAccount, jsonEncode(updated.toJson()));
    await _dropPendingRegistration(account.email);
    debugPrint('[LocalAccount] activated ${account.email}');
  }

  /// Ends the session but keeps the account.
  static Future<void> signOut({bool releaseSession = true}) async {
    await DownloadManager.prepareForAccountChange();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSignedIn, false);
    await CloudAccount.instance.signOut(releaseSession: releaseSession);
    await enterGuestScope();
  }

  /// Keep guest browsing data separate from a signed-out account's lists,
  /// playback history and downloads. The account's data remains available
  /// when that viewer signs in again.
  static Future<void> enterGuestScope() async {
    await AccountDataScope.initialize();
    if (AccountDataScope.owner == null) return;
    await DownloadManager.prepareForAccountChange();
    await ResumeStore.flushPendingWrites();
    await WatchlistStore.flushPendingWrites();
    await PlaybackSyncQueue.instance.flush();
    await EpisodeReminderService.instance.cancelCurrentScopeNotifications();
    await AccountDataScope.activate(null);
    DownloadManager.resumeCurrentAccount();
    PlaybackSyncQueue.resetForAccountChange();
    CloudAccount.instance.onIdentityChanged();
  }

  /// Selects the account namespace for local lists and the pending upload queue.
  ///
  /// Previous accounts keep their own preferences; only unscoped data from the
  /// pre-isolation format is migrated, and only to the first adopted account.
  static Future<void> _adoptIdentity(String email) async {
    await AccountDataScope.initialize();
    final normalized = email.trim().toLowerCase();
    final previous = AccountDataScope.owner;
    if (previous != normalized) {
      // Drain in-flight local mutations before changing the key namespace.
      await DownloadManager.prepareForAccountChange();
      await ResumeStore.flushPendingWrites();
      await WatchlistStore.flushPendingWrites();
      await PlaybackSyncQueue.instance.flush();
      await EpisodeReminderService.instance.cancelCurrentScopeNotifications();
      await AccountDataScope.activate(normalized);
      DownloadManager.resumeCurrentAccount();
      PlaybackSyncQueue.resetForAccountChange();
      CloudAccount.instance.onIdentityChanged();
      debugPrint(
        '[LocalAccount] account data scope changed; cloud state reset',
      );
      return;
    }
    await AccountDataScope.activate(normalized);
    DownloadManager.resumeCurrentAccount();
  }

  /// Deletes the authenticated MJ subscription before removing the Firebase
  /// identity and local data. A server failure leaves the local account intact.
  static Future<String?> remove() async {
    final account = await current();
    try {
      await CloudAccount.instance.prepareForIdentityChange();
    } catch (_) {
      CloudAccount.instance.resumeAfterFailedIdentityChange();
      return 'تعذّر تجهيز بيانات الحساب للحذف. أعد المحاولة.';
    }
    final user = CloudAccount.instance.auth.currentUser;
    if (SubscriptionAccess.configured &&
        account?.activated == true &&
        user == null) {
      CloudAccount.instance.resumeAfterFailedIdentityChange();
      return 'تعذّر تأكيد حساب Firebase؛ سجّل الدخول مجددًا ثم حاول حذف الحساب.';
    }
    if (user != null) {
      final localEmail = account?.email.trim().toLowerCase();
      if (localEmail != null &&
          user.email?.trim().toLowerCase() != localEmail) {
        CloudAccount.instance.resumeAfterFailedIdentityChange();
        return 'تعذّر مطابقة حساب التطبيق مع حساب Firebase.';
      }
      final access = SubscriptionAccess();
      bool serverDeleted;
      try {
        serverDeleted = await access.deleteAccount(user);
      } finally {
        access.close();
      }
      if (!serverDeleted) {
        CloudAccount.instance.resumeAfterFailedIdentityChange();
        return 'تعذّر حذف الاشتراك والأجهزة من الخادم. لم تُحذف بيانات التطبيق؛ أعد المحاولة.';
      }
      if (!await CloudAccount.instance.remove()) {
        CloudAccount.instance.resumeAfterFailedIdentityChange();
        return 'حُذف اشتراك MJ من الخادم، لكن تعذّر حذف حساب Firebase. أعد المحاولة.';
      }
    }
    await DownloadManager.clearCurrentAccountIndex();
    await LocalBackupService.instance.clearCurrentAccountBackup();
    final prefs = await SharedPreferences.getInstance();
    await ResumeStore.clear();
    await ResumeStore.clearFinished();
    await WatchlistStore.clear();
    await EpisodeReminderService.instance.clearCurrentScopeReminders();
    await AccountDataScope.activate(null);
    PlaybackSyncQueue.resetForAccountChange();
    if (account != null) await _dropPendingRegistration(account.email);
    await prefs.remove(_kAccount);
    await prefs.remove(_kPassword);
    await prefs.remove(_kSignedIn);
    CloudAccount.instance.onIdentityChanged();
    return null;
  }

  /// The stored account, if any.
  static Future<LocalAccount?> current() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kAccount);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final account = LocalAccount.fromJson(Map<String, dynamic>.from(decoded));
      if (account == null) return null;
      await AccountDataScope.initialize();
      if (AccountDataScope.owner == null) {
        await _adoptIdentity(account.email);
      }
      return account;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _password() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kPassword);
    if (raw == null || raw.isEmpty) return null;
    try {
      return utf8.decode(base64Decode(raw));
    } catch (_) {
      return null;
    }
  }

  /// Whether an account exists and its session is still open.
  ///
  /// Callers use this as the app gate: no account, or a closed session, means
  /// the local login screen.
  static Future<bool> isSignedIn() async {
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool(_kSignedIn) ?? false)) return false;
    return (await current()) != null;
  }

  /// Same shape Firebase Auth accepts, so local registration can never succeed
  /// with an address the cloud would later reject.
  static final RegExp _emailPattern = RegExp(
    r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)*\.[a-zA-Z]{2,}$',
  );

  static bool _emailOk(String v) => _emailPattern.hasMatch(v.trim());

  /// Firebase's own limits: 6 characters minimum, 4096 maximum. The local floor
  /// is stricter (8) on purpose — a stricter local rule cannot conflict with
  /// Firebase, a looser one would register locally and then fail in the cloud.
  static const int _minPassword = 8;
  static const int _maxPassword = 4096;

  /// Suggested profile name from the e-mail local part.
  static String suggestedName(String email) {
    final local = email.split('@').first.replaceAll(RegExp(r'[._-]+'), ' ');
    final trimmed = local.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.length > 20 ? trimmed.substring(0, 20) : trimmed;
  }
}
