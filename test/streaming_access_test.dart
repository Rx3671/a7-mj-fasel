import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fasel_plus/features/profile/widgets/streaming_blocked_view.dart';
import 'package:fasel_plus/services/streaming_access.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';

/// The decision table the player relies on: which server state may start a
/// network stream, and which one keeps browsing/downloads open.
void main() {
  group('StreamingAccess.kindFor', () {
    test('active subscription allows streaming', () {
      expect(
        StreamingAccess.kindFor(
          const SubscriptionSnapshot(status: SubscriptionStatus.active),
        ),
        StreamingAccessKind.allowed,
      );
    });

    test('expired paid subscription is reported as expired', () {
      expect(
        StreamingAccess.kindFor(
          const SubscriptionSnapshot(status: SubscriptionStatus.expired),
        ),
        StreamingAccessKind.expired,
      );
    });

    test('expired trial is reported separately', () {
      expect(
        StreamingAccess.kindFor(
          const SubscriptionSnapshot(
            status: SubscriptionStatus.expired,
            isTrial: true,
          ),
        ),
        StreamingAccessKind.trialExpired,
      );
    });

    test('no subscription or a rejected code means activation is missing', () {
      for (final status in [
        SubscriptionStatus.required,
        SubscriptionStatus.invalidCode,
      ]) {
        expect(
          StreamingAccess.kindFor(SubscriptionSnapshot(status: status)),
          StreamingAccessKind.missing,
        );
      }
    });

    test('another device and unreachable server stay distinct', () {
      expect(
        StreamingAccess.kindFor(
          const SubscriptionSnapshot(status: SubscriptionStatus.otherDevice),
        ),
        StreamingAccessKind.otherDevice,
      );
      expect(
        StreamingAccess.kindFor(
          const SubscriptionSnapshot(status: SubscriptionStatus.unavailable),
        ),
        StreamingAccessKind.unavailable,
      );
    });
  });

  group('StreamingAccess.check', () {
    test('uses the server answer and keeps its expiry', () async {
      final expires = DateTime(2027, 1, 2, 3, 4);
      final result = await StreamingAccess(
        service: _FakeStatusService(
          SubscriptionSnapshot(
            status: SubscriptionStatus.active,
            expiresAt: expires,
          ),
        ),
      ).check();
      expect(result.isAllowed, isTrue);
      expect(result.expiresAt, expires);
    });

    test('maps an expired server answer to a refusal', () async {
      final result = await StreamingAccess(
        service: _FakeStatusService(
          const SubscriptionSnapshot(status: SubscriptionStatus.expired),
        ),
      ).check();
      expect(result.isAllowed, isFalse);
      expect(result.kind, StreamingAccessKind.expired);
    });

    test(
      'redeem without a signed-in account reports a clear message',
      () async {
        final message = await StreamingAccess(
          service: _FakeStatusService(
            const SubscriptionSnapshot(status: SubscriptionStatus.required),
          ),
        ).redeem('MJ-AAAAA-BBBBB');
        expect(message, contains('تسجيل الدخول'));
      },
    );
  });

  group('StreamingBlockedView', () {
    Future<void> pump(WidgetTester tester, StreamingAccessKind kind) async {
      await tester.pumpWidget(
        MaterialApp(
          home: StreamingBlockedView(kind: kind, onRetry: () {}, onBack: () {}),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('expired subscription says the subscription ended', (
      tester,
    ) async {
      await pump(tester, StreamingAccessKind.expired);
      expect(find.text('انتهى الاشتراك'), findsOneWidget);
      expect(find.text('تجديد الاشتراك'), findsOneWidget);
      expect(
        find.textContaining('شاهد المحتوى المنزّل على جهازك'),
        findsOneWidget,
      );
    });

    testWidgets('expired trial uses the trial wording', (tester) async {
      await pump(tester, StreamingAccessKind.trialExpired);
      expect(find.text('انتهت فترة التجربة'), findsOneWidget);
    });

    testWidgets('missing subscription offers activation', (tester) async {
      await pump(tester, StreamingAccessKind.missing);
      expect(find.text('تفعيل الاشتراك'), findsOneWidget);
    });

    testWidgets('unreachable server offers a retry, not a renewal', (
      tester,
    ) async {
      await pump(tester, StreamingAccessKind.unavailable);
      expect(find.text('تعذّر التحقق من اشتراكك'), findsOneWidget);
      expect(find.text('إعادة المحاولة'), findsOneWidget);
      expect(find.text('تجديد الاشتراك'), findsNothing);
    });

    for (final code in [
      'MJTV-ABCDE-12345',
      'MJTV-TRAIL-ABCD-12345',
      'MJ-AAAAA-BBBBB',
      'MJ-TRAIL-ABCD-12345',
      'MJ-TRAIL-AAAAA',
    ]) {
      testWidgets('a redeemed $code asks the player to retry', (tester) async {
        var retried = false;
        final access = _FakeAccess(
          const SubscriptionSnapshot(status: SubscriptionStatus.active),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: StreamingBlockedView(
              kind: StreamingAccessKind.expired,
              onRetry: () => retried = true,
              onBack: () {},
              access: access,
            ),
          ),
        );

        await tester.tap(find.text('تجديد الاشتراك'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), code.toLowerCase());
        await tester.tap(find.text('تجديد'));
        await tester.pumpAndSettle();

        expect(access.submittedCodes, [code]);
        expect(retried, isTrue);
      });
    }

    testWidgets('malformed code is rejected before redemption', (tester) async {
      var retried = false;
      final access = _FakeAccess(
        const SubscriptionSnapshot(status: SubscriptionStatus.active),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: StreamingBlockedView(
            kind: StreamingAccessKind.expired,
            onRetry: () => retried = true,
            onBack: () {},
            access: access,
          ),
        ),
      );
      await tester.tap(find.text('تجديد الاشتراك'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'invalid');
      await tester.tap(find.text('تجديد'));
      await tester.pumpAndSettle();

      expect(access.submittedCodes, isEmpty);
      expect(retried, isFalse);
      expect(
        find.text('صيغة الرمز غير صحيحة. تحقّق من إدخاله وحاول مجددًا.'),
        findsOneWidget,
      );
    });
  });
}

class _FakeStatusService extends SubscriptionStatusService {
  _FakeStatusService(this._snapshot);

  final SubscriptionSnapshot _snapshot;

  @override
  Future<SubscriptionSnapshot> load() async => _snapshot;

  @override
  Future<User?> user() async => null;
}

/// Accepts any well-formed code and reports an active subscription, so the
/// widget can be driven without the network.
class _FakeAccess extends StreamingAccess {
  _FakeAccess(this.snapshot);

  final SubscriptionSnapshot snapshot;
  final List<String> submittedCodes = [];

  @override
  Future<SubscriptionSnapshot> redeemSnapshot(String code) async {
    submittedCodes.add(code);
    return snapshot;
  }
}
