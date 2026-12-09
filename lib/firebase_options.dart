// ignore_for_file: avoid_classes_with_only_static_members

import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;

/// Hand-written Firebase options for iOS.
///
/// Kept hand-written instead of the `flutterfire configure` output so the values
/// live in one reviewed place. The app initialises with these explicit options;
/// the matching plist is also kept under ios/Runner for native tooling.
class DefaultFirebaseOptions {
  // Values synchronized from ios/Runner/GoogleService-Info.plist.
  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyA9KphNWu1RH0VPGypqeobRhPaAZWASH2s',
    appId: '1:910223855292:ios:7487e5edcdc3c3eef0cab9',
    messagingSenderId: '910223855292',
    projectId: 'duomatch-bb--ai',
    storageBucket: 'duomatch-bb--ai.firebasestorage.app',
    iosBundleId: 'com.mjeed.mjtv',
  );

  static FirebaseOptions get currentPlatform {
    if (kIsWeb) return ios;
    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        return ios;
      default:
        // Android / Windows / Linux have no project configured; callers guard
        // against this and stay local-only.
        return ios;
    }
  }
}
