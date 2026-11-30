// Platform initialization for non-web platforms
import 'dart:io';
import 'package:media_kit/media_kit.dart';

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
  
  // Initialize MediaKit for the main player only.
  MediaKit.ensureInitialized();

  // `video_player` (the trailer) now uses its native platform implementation
  // everywhere: AVPlayer on iOS, ExoPlayer on Android, etc. The media_kit shim is
  // deliberately not registered because libmpv was the source of the stream-open
  // failures, and native playback is the stable, low-complexity choice.
}

