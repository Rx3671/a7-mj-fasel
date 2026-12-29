import 'package:fasel_plus/firebase_options.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';

void main() {
  TargetPlatform? originalPlatform;

  setUp(() {
    originalPlatform = debugDefaultTargetPlatformOverride;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = originalPlatform;
  });

  test('Windows uses the registered web Firebase application', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;

    final options = DefaultFirebaseOptions.currentPlatform;
    expect(options.apiKey, 'AIzaSyB42I71jq5X803Htpz5UNJNHEN7r0_apCg');
    expect(options.authDomain, 'duomatch-bb--ai.firebaseapp.com');
    expect(
      options.databaseURL,
      'https://duomatch-bb--ai-default-rtdb.firebaseio.com',
    );
    expect(options.appId, '1:910223855292:web:8203ddd8c4ef71c1f0cab9');
    expect(options.messagingSenderId, '910223855292');
    expect(options.projectId, 'duomatch-bb--ai');
    expect(options.storageBucket, 'duomatch-bb--ai.firebasestorage.app');
    expect(options.measurementId, 'G-B3FZLCK2ZR');
  });

  test('unconfigured native platforms fail closed', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    expect(
      () => DefaultFirebaseOptions.currentPlatform,
      throwsUnsupportedError,
    );
  });
}
