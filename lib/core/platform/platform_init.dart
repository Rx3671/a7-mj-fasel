// Platform initialization for non-web platforms
import 'dart:io';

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

  // Every video surface (trailer and main player) now uses `video_player`,
  // which maps to AVPlayer on iOS. libmpv (media_kit) is no longer initialized
  // or registered anywhere, so the iOS build stops linking it entirely.
}

