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
    iOS: true,     // Enabled for high-performance 4K HLS
    android: true, // Enabled for high-performance 4K HLS
  );
}

