import 'package:fasel_plus/services/cloud_account.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows requests memory-only Firestore before first collection', () {
    final settings = CloudAccount.firestoreSettingsForPlatform(
      isWeb: false,
      platform: TargetPlatform.windows,
    );
    expect(settings, isNotNull);
    expect(settings!.persistenceEnabled, isFalse);
  });

  test('other native platforms and web retain default Firestore settings', () {
    for (final platform in TargetPlatform.values) {
      if (platform == TargetPlatform.windows) continue;
      expect(
        CloudAccount.firestoreSettingsForPlatform(
          isWeb: false,
          platform: platform,
        ),
        isNull,
      );
    }
    expect(
      CloudAccount.firestoreSettingsForPlatform(
        isWeb: true,
        platform: TargetPlatform.windows,
      ),
      isNull,
    );
  });
}
