import 'package:firebase_auth/firebase_auth.dart';

import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/local_account_store.dart';
import 'package:fasel_plus/services/subscription_access.dart';

/// What the settings card shows about the server-enforced subscription.
class SubscriptionSnapshot {
  const SubscriptionSnapshot({
    required this.status,
    this.expiresAt,
    this.isTrial = false,
  });

  final SubscriptionStatus status;
  final DateTime? expiresAt;

  /// True when the running (or last) subscription came from a trial code, so
  /// the UI can say «انتهت فترة التجربة» instead of «انتهى الاشتراك».
  final bool isTrial;

  bool get isActive => status == SubscriptionStatus.active;

  /// The renew action is disabled while a subscription is running.
  bool get canRenew => !isActive;

  String get statusLabel => switch (status) {
    SubscriptionStatus.active => 'ساري',
    SubscriptionStatus.expired => 'منتهي',
    SubscriptionStatus.required => 'لا يوجد اشتراك',
    SubscriptionStatus.invalidCode => 'رمز غير صالح',
    SubscriptionStatus.otherDevice => 'مفعّل على جهاز آخر',
    SubscriptionStatus.deviceLimit => 'بلغ الحساب حد الأجهزة المسجلة',
    SubscriptionStatus.unavailable => 'تعذّر التحقق',
  };

  /// `yyyy/MM/dd`, or a dash when the server did not send an expiry.
  String get expiresLabel {
    final date = expiresAt?.toLocal();
    if (date == null) return '—';
    String two(int value) => value.toString().padLeft(2, '0');
    return '${date.year}/${two(date.month)}/${two(date.day)}';
  }
}

/// Read-only subscription status for display, using the same session the gate
/// uses. It never creates or rotates a session; a missing session is reported as
/// "no subscription" so opening settings cannot consume rate limit.
class SubscriptionStatusService {
  SubscriptionStatusService({
    SubscriptionAccess? access,
    Future<User?> Function()? currentUser,
    Future<bool> Function(User user)? matchesLocalAccount,
  }) : _access = access ?? SubscriptionAccess(),
       _currentUser = currentUser ?? _defaultUser,
       _matchesLocalAccount = matchesLocalAccount ?? _defaultMatchesLocal,
       _ownsAccess = access == null;

  final SubscriptionAccess _access;
  final Future<User?> Function() _currentUser;
  final Future<bool> Function(User user) _matchesLocalAccount;
  final bool _ownsAccess;

  static Future<User?> _defaultUser() async {
    if (!await CloudAccount.instance.init().timeout(
      const Duration(seconds: 6),
    )) {
      return null;
    }
    if (!CloudAccount.instance.enabled) return null;
    return CloudAccount.instance.auth.currentUser;
  }

  static Future<bool> _defaultMatchesLocal(User user) async {
    final account = await LocalAccountStore.current();
    final email = user.email?.trim().toLowerCase();
    return account != null &&
        email != null &&
        email.isNotEmpty &&
        email == account.email.trim().toLowerCase();
  }

  Future<SubscriptionSnapshot> load() async {
    try {
      final user = await _currentUser().timeout(const Duration(seconds: 8));
      if (user == null) {
        return const SubscriptionSnapshot(
          status: SubscriptionStatus.unavailable,
        );
      }
      if (!await _matchesLocalAccount(
        user,
      ).timeout(const Duration(seconds: 3))) {
        return const SubscriptionSnapshot(
          status: SubscriptionStatus.unavailable,
        );
      }
      final hasSession = await _access
          .hasSession(user)
          .timeout(const Duration(seconds: 3));
      if (!hasSession) {
        return const SubscriptionSnapshot(status: SubscriptionStatus.required);
      }
      final check = await _access
          .status(user)
          .timeout(const Duration(seconds: 10));
      return SubscriptionSnapshot(
        status: check.status,
        expiresAt: check.expiresAt,
        isTrial: check.isTrial,
      );
    } on Exception {
      return const SubscriptionSnapshot(status: SubscriptionStatus.unavailable);
    }
  }

  Future<DeviceListResult?> devices() async {
    try {
      final user = await _currentUser().timeout(const Duration(seconds: 8));
      if (user == null || !await _matchesLocalAccount(user)) return null;
      return _access.devices(user).timeout(const Duration(seconds: 8));
    } on Exception {
      return null;
    }
  }

  Future<bool> selectStreamingDevice(String deviceId) async {
    try {
      final user = await _currentUser().timeout(const Duration(seconds: 8));
      if (user == null || !await _matchesLocalAccount(user)) return false;
      return _access
          .selectStreamingDevice(user, deviceId)
          .timeout(const Duration(seconds: 8));
    } on Exception {
      return false;
    }
  }

  Future<bool> removeDevice(String deviceId) async {
    try {
      final user = await _currentUser().timeout(const Duration(seconds: 8));
      if (user == null || !await _matchesLocalAccount(user)) return false;
      return _access
          .removeDevice(user, deviceId)
          .timeout(const Duration(seconds: 8));
    } on Exception {
      return false;
    }
  }

  /// Redeems a renewal/activation code and returns the resulting snapshot.
  Future<SubscriptionSnapshot> redeem(User user, String code) async {
    final check = await _access
        .redeem(user, code)
        .timeout(const Duration(seconds: 12));
    return SubscriptionSnapshot(
      status: check.status,
      expiresAt: check.expiresAt,
      isTrial: check.isTrial,
    );
  }

  Future<User?> user() => _currentUser();

  void close() {
    if (_ownsAccess) _access.close();
  }
}
