import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';

class _User implements User {
  _User(this.uid);
  @override
  final String uid;
  @override
  String? get email => 'member@example.test';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Access extends SubscriptionAccess {
  bool session = true;
  bool closed = false;
  int statusCalls = 0;
  SubscriptionCheck statusResult = const SubscriptionCheck(
    SubscriptionStatus.active,
    validFor: Duration(days: 30),
    expiresAt: null,
  );
  SubscriptionCheck redeemResult = const SubscriptionCheck(
    SubscriptionStatus.active,
  );

  @override
  Future<bool> hasSession(User user) async => session;

  @override
  Future<SubscriptionCheck> status(User user) async {
    statusCalls++;
    return statusResult;
  }

  @override
  Future<SubscriptionCheck> redeem(User user, String code) async =>
      redeemResult;

  @override
  void close() {
    closed = true;
    super.close();
  }
}

_User? _user = _User('member');
bool _matches = true;

void main() {
  setUp(() {
    _user = _User('member');
    _matches = true;
  });

  SubscriptionStatusService service(_Access access) =>
      SubscriptionStatusService(
        access: access,
        currentUser: () async => _user,
        matchesLocalAccount: (user) async => _matches,
      );

  test('active subscription shows its end date and disables renew', () async {
    final access = _Access()
      ..statusResult = SubscriptionCheck(
        SubscriptionStatus.active,
        validFor: const Duration(days: 30),
        expiresAt: DateTime.utc(2027, 1, 2, 12),
      );
    final snapshot = await service(access).load();
    expect(snapshot.status, SubscriptionStatus.active);
    expect(snapshot.isActive, isTrue);
    expect(snapshot.canRenew, isFalse);
    expect(snapshot.statusLabel, 'ساري');
    expect(snapshot.expiresLabel, '2027/01/02');
  });

  test('expired subscription keeps the date and enables renew', () async {
    final access = _Access()
      ..statusResult = SubscriptionCheck(
        SubscriptionStatus.expired,
        expiresAt: DateTime.utc(2026, 11, 1, 12),
      );
    final snapshot = await service(access).load();
    expect(snapshot.status, SubscriptionStatus.expired);
    expect(snapshot.canRenew, isTrue);
    expect(snapshot.statusLabel, 'منتهي');
    expect(snapshot.expiresLabel, '2026/11/01');
  });

  test('no session is reported without calling the status endpoint', () async {
    final access = _Access()..session = false;
    final snapshot = await service(access).load();
    expect(snapshot.status, SubscriptionStatus.required);
    expect(snapshot.canRenew, isTrue);
    expect(snapshot.expiresLabel, '—');
    expect(access.statusCalls, 0);
  });

  test('missing user or a different local account is unavailable', () async {
    final access = _Access();
    _user = null;
    expect(
      (await service(access).load()).status,
      SubscriptionStatus.unavailable,
    );
    _user = _User('member');
    _matches = false;
    expect(
      (await service(access).load()).status,
      SubscriptionStatus.unavailable,
    );
    expect(access.statusCalls, 0);
  });

  test('redeem maps the server answer for the dialog', () async {
    final access = _Access()
      ..redeemResult = const SubscriptionCheck(SubscriptionStatus.invalidCode);
    final snapshot = await service(
      access,
    ).redeem(_User('member'), 'MJ-ABCDE-23456');
    expect(snapshot.status, SubscriptionStatus.invalidCode);
  });
}
