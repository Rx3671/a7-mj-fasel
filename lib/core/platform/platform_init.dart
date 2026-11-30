// Platform initialization for non-web platforms
import 'dart:io';
import 'package:media_kit/media_kit.dart';
import 'package:video_player_media_kit/video_player_media_kit.dart';

class MyHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context)
      ..badCertificateCallback =
          (X509Certificate cert, String host, int port) => true;
  }
}

void initPlatform() {
  HttpOverrides.global = MyHttpOverrides();
  
  // Initialize MediaKit for all platforms to reach maximum performance
  MediaKit.ensureInitialized();
  
  VideoPlayerMediaKit.ensureInitialized(
    windows: true,
    linux: true,
    macOS: true,
    // Native AVPlayer on iOS: libmpv was the source of every stream-open
    // failure here (analyseduration units, host variant opens, trailer timeout).
    // The trailer uses `video_player`, so this routes it to AVFoundation, which
    // is Apple's own HLS engine and the stable choice for this iOS-only app.
    iOS: false,
    android: true, // Enabled for high-performance 4K HLS
  );
}

