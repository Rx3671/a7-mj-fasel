import 'package:flutter_test/flutter_test.dart';

import 'package:fasel_plus/features/profile/subscription_activation_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
