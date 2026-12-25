import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fasel_plus/features/profile/subscription_activation_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('activation screen requires a code and offers purchase', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: SubscriptionActivationPage()),
    );

    expect(find.text('رمز الاشتراك'), findsOneWidget);
    expect(find.text('شراء اشتراك'), findsOneWidget);
    final activateButton = find.widgetWithText(
      ElevatedButton,
      'تفعيل الاشتراك',
    );
    expect(activateButton, findsOneWidget);

    await tester.tap(activateButton);
    await tester.pumpAndSettle();
    expect(find.text('أدخل رمز الاشتراك للمتابعة.'), findsOneWidget);
  });

  test('accepts only credential-free HTTPS purchase URLs', () {
    expect(
      isValidSubscriptionPurchaseUrl('https://store.example.test/plans'),
      isTrue,
    );
    expect(
      isValidSubscriptionPurchaseUrl('http://store.example.test/plans'),
      isFalse,
    );
    expect(isValidSubscriptionPurchaseUrl('https:///plans'), isFalse);
    expect(
      isValidSubscriptionPurchaseUrl(
        'https://user:password@store.example.test',
      ),
      isFalse,
    );
    expect(isValidSubscriptionPurchaseUrl('not a url'), isFalse);
  });
}
