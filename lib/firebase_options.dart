// ignore_for_file: avoid_classes_with_only_static_members

import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

/// Firebase configuration per application registration.
///
/// The Windows Firebase C++ SDK uses the project's web-app registration. Keep
/// that registration separate from the iOS app ID/API key; the admin web client
/// owns the matching web credentials.
class DefaultFirebaseOptions {
  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyA9KphNWu1RH0VPGypqeobRhPaAZWASH2s',
    appId: '1:910223855292:ios:7487e5edcdc3c3eef0cab9',
    messagingSenderId: '910223855292',
    projectId: 'duomatch-bb--ai',
    storageBucket: 'duomatch-bb--ai.firebasestorage.app',
    iosBundleId: 'com.mjeed.mjtv',
  );

  /// Web app registration also used by the Windows Firebase C++ SDK.
  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyB42I71jq5X803Htpz5UNJNHEN7r0_apCg',
    authDomain: 'duomatch-bb--ai.firebaseapp.com',
    databaseURL: 'https://duomatch-bb--ai-default-rtdb.firebaseio.com',
    appId: '1:910223855292:web:8203ddd8c4ef71c1f0cab9',
    messagingSenderId: '910223855292',
    projectId: 'duomatch-bb--ai',
    storageBucket: 'duomatch-bb--ai.firebasestorage.app',
    measurementId: 'G-B3FZLCK2ZR',
  );

  static const FirebaseOptions windows = web;

  static FirebaseOptions get currentPlatform {
    if (kIsWeb) return web;
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => ios,
      TargetPlatform.windows => windows,
      TargetPlatform.android ||
      TargetPlatform.linux ||
      TargetPlatform.fuchsia => throw UnsupportedError(
        'Firebase options have not been configured for $defaultTargetPlatform.',
      ),
    };
  }
}
