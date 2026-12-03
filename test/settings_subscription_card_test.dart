import 'package:fasel_plus/features/profile/settings_page.dart';
import 'package:fasel_plus/services/fasel_service.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _User implements User {
  @override
  String get uid => 'member';
  @override
  String? get email => 'member@example.test';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoNetworkService implements FaselService {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Settings must not call the service in this test');
}

class _FakeStatus extends SubscriptionStatusService {
  _FakeStatus(this.snapshot);

  SubscriptionSnapshot snapshot;
  int redeems = 0;
  String? lastCode;

  @override
  Future<SubscriptionSnapshot> load() async => snapshot;

  @override
  Future<User?> user() async => _User();

  @override
  Future<SubscriptionSnapshot> redeem(User user, String code) async {
    redeems++;
    lastCode = code;
    return snapshot;
  }

  @override
  void close() {}
}

Future<void> mount(WidgetTester tester, _FakeStatus status) async {
  await tester.pumpWidget(
    MaterialApp(
      home: SettingsPage(
        service: _NoNetworkService(),
        subscriptionService: status,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('an active subscription shows its expiry and disables renew', (
    tester,
  ) async {
    final status = _FakeStatus(
      SubscriptionSnapshot(
        status: SubscriptionStatus.active,
        expiresAt: DateTime.utc(2027, 1, 2, 12),
      ),
    );
    await mount(tester, status);
    expect(find.text('ساري'), findsOneWidget);
    expect(find.text('2027/01/02'), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'تجديد الاشتراك').first,
    );
    expect(button.onPressed, isNull);
    expect(find.text('التجديد يتاح عند انتهاء الاشتراك الحالي.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an expired subscription enables renew and asks for the code', (
    tester,
  ) async {
    final status = _FakeStatus(
      SubscriptionSnapshot(
        status: SubscriptionStatus.expired,
        expiresAt: DateTime.utc(2026, 11, 1, 12),
      ),
    );
    await mount(tester, status);
    expect(find.text('منتهي'), findsOneWidget);
    expect(find.text('2026/11/01'), findsOneWidget);
    final buttonFinder = find.widgetWithText(FilledButton, 'تجديد الاشتراك').first;
    expect(tester.widget<FilledButton>(buttonFinder).onPressed, isNotNull);

    await tester.tap(buttonFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // The dialog asks for the code before any server call.
    expect(find.text('تجديد الاشتراك'), findsWidgets);
    expect(find.byType(TextField), findsOneWidget);
    expect(status.redeems, 0);

    // A malformed code is rejected locally.
    await tester.enterText(find.byType(TextField), 'abc');
    await tester.tap(find.widgetWithText(FilledButton, 'تجديد'));
    await tester.pump();
    expect(status.redeems, 0);
    expect(find.textContaining('صيغة الكود غير صحيحة'), findsOneWidget);

    // A valid code is redeemed once and the card flips to active.
    status.snapshot = SubscriptionSnapshot(
      status: SubscriptionStatus.active,
      expiresAt: DateTime.utc(2028, 1, 2, 12),
    );
    await tester.enterText(find.byType(TextField), 'mj-abcde-23456');
    await tester.tap(find.widgetWithText(FilledButton, 'تجديد'));
    await tester.pumpAndSettle();
    expect(status.redeems, 1);
    expect(status.lastCode, 'MJ-ABCDE-23456');
    expect(find.text('ساري'), findsOneWidget);
    expect(find.text('2028/01/02'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
