import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/cloud_account.dart';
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

  /// Registers the account, replacing any previous one.
  ///
  /// Returns an error message, or null on success.
  ///
  /// The record is stored as **not activated** while the subscription server is
  /// configured: the account exists (the cloud user is created here) but the
  /// app refuses to open it until [markActivated] runs from the activation page.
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
    if (display.length < 2) return 'اسم البروفايل يجب ألا يقل عن حرفين';
    if (display.length > 20) return 'اسم البروفايل يجب ألا يزيد عن 20 حرفاً';

    // A new account may replace the current local identity. The subscription
    // session service enforces one active device per account across devices.
    final hasAccount = await current() != null;

    final prefs = await SharedPreferences.getInstance();
    final account = LocalAccount(
      email: mail,
      name: display,
      createdAt: DateTime.now(),
      avatarUrl: avatarUrl,
      activated: !SubscriptionAccess.configured,
    );
    if (SubscriptionAccess.configured) {
      final created = await CloudAccount.instance.register(
        email: mail,
        password: password,
        name: display,
        avatarUrl: avatarUrl,
        createdAt: account.createdAt,
        requireNew: true,
      );
      if (!created)
        return 'تعذّر إنشاء الحساب السحابي. تحقق من الاتصال أو جرّب تسجيل الدخول.';
      if (hasAccount) await _clearLocalIdentity();
    }
    await prefs.setString(_kAccount, jsonEncode(account.toJson()));
    if (SubscriptionAccess.configured) {
      await prefs.remove(_kPassword);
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
    debugPrint('[LocalAccount] registered $mail');
    return null;
  }

  /// Opens the session for an account Firebase already authenticated.
  ///
  /// The Google profile is **not** pulled over an existing one: the name and
  /// avatar the user set in this app stay, and Google's values are used only when
  /// there is no local account yet (fresh install). Signing in must not silently
  /// rewrite the profile the user chose. No password is written — Firebase Auth
  /// owns the credential.
  /// Returns an error message, or null on success.
  static Future<String?> mirrorGoogleAccount({
    required String email,
    required String name,
    required String avatarUrl,
    bool activated = true,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final mail = email.trim().toLowerCase();
    final stored = await current();
    // A different Google address is a different identity on this device: its
    // own profile, activation state and lists, never the previous account's.
    final existing = stored != null && stored.email.trim().toLowerCase() == mail
        ? stored
        : null;
    final cloud = existing == null
        ? await CloudAccount.instance.fetchProfile()
        : null;

    final account = LocalAccount(
      email: mail,
      // Keep the local profile when one exists; only seed it on first sign-in.
      name:
          existing?.name ??
          (cloud != null && cloud.name.trim().isNotEmpty
              ? cloud.name
              : (name.isEmpty ? suggestedName(mail) : name)),
      createdAt: existing?.createdAt ?? DateTime.now(),
      avatarUrl: existing?.avatarUrl.isNotEmpty == true
          ? existing!.avatarUrl
          : (cloud != null && cloud.avatar.isNotEmpty
                ? cloud.avatar
                : avatarUrl),
      activated: existing?.activated ?? activated,
    );
    await prefs.setString(_kAccount, jsonEncode(account.toJson()));
    await prefs.setBool(_kSignedIn, true);
    await _adoptIdentity(mail);
    debugPrint('[LocalAccount] session opened for Google account $mail');
    return null;
  }

  /// Updates the profile name and avatar of the stored account.
  static Future<String?> updateProfile({
    required String name,
    required String avatarUrl,
  }) async {
    final account = await current();
    if (account == null) return 'لا يوجد حساب';
    final display = name.trim();
    if (display.length < 2) return 'اسم البروفايل يجب ألا يقل عن حرفين';
    if (display.length > 20) return 'اسم البروفايل يجب ألا يزيد عن 20 حرفاً';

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
      final stored = await current();
      // Signing into a different address is a different identity: the previous
      // profile must not follow it. Only the same account keeps its local name
      // and avatar.
      final existing =
          stored != null && stored.email.trim().toLowerCase() == normalizedEmail
          ? stored
          : null;
      final authenticated = await CloudAccount.instance.signIn(
        normalizedEmail,
        password,
        allowCreate: false,
      );
      if (!authenticated) {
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
      unawaited(CloudAccount.instance.hydrateLocal());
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
        if (ok) unawaited(CloudAccount.instance.hydrateLocal());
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
      final updated = await CloudAccount.instance.changePassword(
        newPassword,
        currentPassword: currentPassword,
      );
      if (!updated)
        return 'تعذّر تغيير كلمة المرور. تحقق من كلمة المرور الحالية.';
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

    final stored = await _password();
    if (stored == null || stored != password) {
      return 'كلمة المرور الحالية غير صحيحة';
    }

    final error = await CloudAccount.instance.changeEmail(
      newEmail: mail,
      password: password,
    );
    if (error != null) return error;

    final prefs = await SharedPreferences.getInstance();
    final updated = LocalAccount(
      email: mail,
      name: account.name,
      createdAt: account.createdAt,
      avatarUrl: account.avatarUrl,
      activated: account.activated,
    );
    await prefs.setString(_kAccount, jsonEncode(updated.toJson()));
    await prefs.setString(_kDataOwner, mail);
    // Keep the admin device row showing the new address.
    unawaited(
      CloudAccount.instance.publishDevice(email: mail, name: account.name),
    );
    debugPrint('[LocalAccount] email changed to $mail');
    return null;
  }

  /// Checks the stored password without any cloud traffic.
  static Future<bool> verifyPassword(String password) async {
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
    debugPrint('[LocalAccount] activated ${account.email}');
  }

  /// Ends the session but keeps the account.
  static Future<void> signOut() async {
    final prefs = await SharedPreferences.getInstance();
    await CloudAccount.instance.signOut();
    await prefs.setBool(_kSignedIn, false);
  }

  /// Pref holding the e-mail that owns the local lists.
  ///
  /// The lists are per-account, not per-device: without this, signing out and
  /// creating a new account showed the previous account's watchlist, resume points
  /// and finished titles.
  static const String _kDataOwner = 'local_data_owner';

  /// Clears the per-account data when a different account takes the device.
  ///
  /// Same e-mail keeps its data; any other identity starts empty, and the
  /// cloud service forgets the previous account's sync state so nothing from it
  /// is written into (or suppresses) the next account's document.
  static Future<void> _adoptIdentity(String email) async {
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getString(_kDataOwner);
    final normalized = email.trim().toLowerCase();
    if (previous != normalized) {
      if (previous != null) {
        await ResumeStore.clear();
        await ResumeStore.clearFinished();
        await WatchlistStore.clear();
      }
      CloudAccount.instance.onIdentityChanged();
      debugPrint(
        '[LocalAccount] identity changed to $normalized; '
        'local lists cleared and cloud sync state reset',
      );
    }
    await prefs.setString(_kDataOwner, normalized);
  }

  /// Clears the previous local identity and account-owned lists.
  static Future<void> _clearLocalIdentity() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kAccount);
    await prefs.remove(_kPassword);
    await prefs.remove(_kSignedIn);
    await prefs.remove(_kDataOwner);
    await ResumeStore.clear();
    await ResumeStore.clearFinished();
    await WatchlistStore.clear();
    CloudAccount.instance.onIdentityChanged();
    debugPrint('[LocalAccount] previous identity cleared');
  }

  /// Deletes the account and the session.
  static Future<void> remove() async {
    unawaited(CloudAccount.instance.remove());
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kAccount);
    await prefs.remove(_kPassword);
    await prefs.remove(_kSignedIn);
    // The device is no longer owned by any identity, and the lists belonged to
    // the account that just disappeared.
    await prefs.remove(_kDataOwner);
    await ResumeStore.clear();
    await ResumeStore.clearFinished();
    await WatchlistStore.clear();
    CloudAccount.instance.onIdentityChanged();
  }

  /// The stored account, if any.
  static Future<LocalAccount?> current() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kAccount);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map
          ? LocalAccount.fromJson(Map<String, dynamic>.from(decoded))
          : null;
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
