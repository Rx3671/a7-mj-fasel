import 'package:fasel_plus/features/profile/account_settings_page.dart';
import 'package:fasel_plus/features/profile/widgets/renew_subscription_sheet.dart';
import 'package:fasel_plus/features/profile/widgets/subscription_status_card.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _User implements User {
  @override
  String get uid => 'member';
  @override
  String? get email => 'member@example.test';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStatus extends SubscriptionStatusService {
  _FakeStatus(this.snapshot);
  SubscriptionSnapshot snapshot;
  @override
  Future<SubscriptionSnapshot> load() async => snapshot;
  @override
  Future<User?> user() async => _User();
  @override
  void close() {}
}

Widget harness(Widget child) => MaterialApp(
  home: Scaffold(
    body: Center(child: SizedBox(width: 400, child: child)),
  ),
);

void main() {
  testWidgets('account settings hosts the subscription card', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final status = _FakeStatus(
      SubscriptionSnapshot(
        status: SubscriptionStatus.active,
        expiresAt: DateTime.utc(2027, 1, 2, 12),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: AccountSettingsPage(subscriptionService: status)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('الاشتراك'), findsOneWidget);
    expect(find.text('ساري'), findsOneWidget);
    expect(find.text('2027/01/02'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an active subscription shows its expiry and disables renew', (
    tester,
  ) async {
    var renewTaps = 0;
    await tester.pumpWidget(
      harness(
        SubscriptionStatusCard(
          snapshot: SubscriptionSnapshot(
            status: SubscriptionStatus.active,
            expiresAt: DateTime.utc(2027, 1, 2, 12),
          ),
          loading: false,
          onRenew: () => renewTaps++,
        ),
      ),
    );
    expect(find.text('ساري'), findsOneWidget);
    expect(find.text('2027/01/02'), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'تجديد الاشتراك'),
    );
    expect(button.onPressed, isNull);
    expect(
      find.text('التجديد يتاح عند انتهاء الاشتراك الحالي.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an expired subscription enables renew', (tester) async {
    var renewTaps = 0;
    await tester.pumpWidget(
      harness(
        SubscriptionStatusCard(
          snapshot: SubscriptionSnapshot(
            status: SubscriptionStatus.expired,
            expiresAt: DateTime.utc(2026, 11, 1, 12),
          ),
          loading: false,
          onRenew: () => renewTaps++,
        ),
      ),
    );
    expect(find.text('منتهي'), findsOneWidget);
    expect(find.text('2026/11/01'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'تجديد الاشتراك'));
    expect(renewTaps, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the renew sheet validates the code before submitting it', (
    tester,
  ) async {
    final submitted = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showRenewSubscriptionSheet(
                context,
                onSubmit: (code) async {
                  submitted.add(code);
                  return SubscriptionSnapshot(
                    status: SubscriptionStatus.active,
                    expiresAt: DateTime.utc(2028, 1, 2, 12),
                  );
                },
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    // A bottom sheet, not a centred alert dialog.
    expect(find.byType(AlertDialog), findsNothing);
    // And a compact one: it must not fill the screen like a page.
    final sheetHeight = tester
        .getSize(find.byType(RenewSubscriptionSheet))
        .height;
    expect(sheetHeight, lessThanOrEqualTo(400));

    await tester.enterText(find.byType(TextField), 'abc');
    await tester.tap(find.widgetWithText(ElevatedButton, 'تجديد'));
    await tester.pump();
    expect(submitted, isEmpty);
    expect(find.textContaining('صيغة الكود غير صحيحة'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'mj-abcde-23456');
    await tester.tap(find.widgetWithText(ElevatedButton, 'تجديد'));
    await tester.pumpAndSettle();
    expect(submitted, ['MJ-ABCDE-23456']);
    expect(find.byType(TextField), findsNothing);
  });
}
