// ignore_for_file: avoid_classes_with_only_static_members

import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;

/// Hand-written Firebase options for iOS.
///
/// Kept hand-written instead of the `flutterfire configure` output so the values
/// live in one reviewed place and no Xcode project edit is needed: the app
/// initialises with explicit options and never relies on the bundled
/// GoogleService-Info.plist being picked up by the build.
class DefaultFirebaseOptions {
  // Register a Firebase app for com.mjeed.mjtv and replace the related IDs
  // with Firebase's generated values before enabling cloud auth in production.
  // Never infer app/client IDs from the previous bundle ID. Android, macOS, web,
  // Windows, and Linux require their own Firebase registrations/options too.
  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyA9KphNWu1RH0VPGypqeobRhPaAZWASH2s',
    appId: '1:910223855292:ios:d0450244b4891f52f0cab9',
    messagingSenderId: '910223855292',
    projectId: 'duomatch-bb--ai',
    storageBucket: 'duomatch-bb--ai.firebasestorage.app',
    iosBundleId: 'com.mjeed.mjtv',
    iosClientId:
        '910223855292-ubp8d963m94dvmbeau7og9c05b597n3a.apps.googleusercontent.com',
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
