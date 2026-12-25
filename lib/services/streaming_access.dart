import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';

/// Why streaming is allowed or not.
///
/// Browsing the app and playing downloaded files never reach this check; it is
/// the rule for the streams the server did not hand over as local files.
enum StreamingAccessKind {
  allowed,

  /// The subscription ended (trial or paid code).
  expired,
  trialExpired,

  /// The account has no subscription yet.
  missing,

  /// The account is signed in on another device.
  otherDevice,

  /// The server could not be reached or answered with an unknown state.
  unavailable,
}

class StreamingAccessResult {
  const StreamingAccessResult(this.kind, {this.expiresAt});

  final StreamingAccessKind kind;
  final DateTime? expiresAt;

  bool get isAllowed => kind == StreamingAccessKind.allowed;
}

/// Decides whether a network stream may start.
///
/// The subscription server stays the authority: this only mirrors its answer
/// into a small enum the player and the blocked screen can act on. It never
/// blocks browsing, downloads, or an already-running page.
class StreamingAccess {
  StreamingAccess({SubscriptionStatusService? service})
    : _service = service ?? SubscriptionStatusService(),
      _ownsService = service == null;

  final SubscriptionStatusService _service;
  final bool _ownsService;

  static StreamingAccessKind kindFor(SubscriptionSnapshot snapshot) {
    switch (snapshot.status) {
      case SubscriptionStatus.active:
        return StreamingAccessKind.allowed;
      case SubscriptionStatus.expired:
        return snapshot.isTrial
            ? StreamingAccessKind.trialExpired
            : StreamingAccessKind.expired;
      case SubscriptionStatus.otherDevice:
      case SubscriptionStatus.deviceLimit:
        return StreamingAccessKind.otherDevice;
      case SubscriptionStatus.required:
      case SubscriptionStatus.invalidCode:
        return StreamingAccessKind.missing;
      case SubscriptionStatus.unavailable:
        return StreamingAccessKind.unavailable;
    }
  }

  Future<StreamingAccessResult> check() async {
    if (!SubscriptionAccess.configured) {
      return const StreamingAccessResult(StreamingAccessKind.unavailable);
    }
    try {
      final snapshot = await _service.load();
      return StreamingAccessResult(
        kindFor(snapshot),
        expiresAt: snapshot.expiresAt,
      );
    } on Exception {
      return const StreamingAccessResult(StreamingAccessKind.unavailable);
    }
  }

  /// Redeems a code from the blocked screen. Returns null on success, or a
  /// short message the dialog can show.
  Future<String?> redeem(String code) async {
    final user = await _service.user();
    if (user == null) return 'تعذّر تأكيد الحساب. أعد تسجيل الدخول ثم حاول.';
    try {
      final snapshot = await _service.redeem(user, code);
      if (snapshot.status == SubscriptionStatus.active) return null;
      return switch (snapshot.status) {
        SubscriptionStatus.invalidCode => 'الرمز غير صالح أو سبق استخدامه.',
        SubscriptionStatus.otherDevice => 'الحساب مفعّل على جهاز آخر.',
        SubscriptionStatus.required => 'لم يُعثر على اشتراك لهذا الحساب.',
        _ => 'تعذّر التحقق من الرمز. تحقّق من اتصالك وحاول مجددًا.',
      };
    } on Exception {
      return 'تعذّر التحقق من الرمز. تحقّق من اتصالك وحاول مجددًا.';
    }
  }

  Future<SubscriptionSnapshot> redeemSnapshot(String code) async {
    final user = await _service.user();
    if (user == null) {
      return const SubscriptionSnapshot(status: SubscriptionStatus.unavailable);
    }
    return _service.redeem(user, code);
  }

  void close() {
    if (_ownsService) _service.close();
  }
}
