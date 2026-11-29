import 'package:flutter/foundation.dart';

enum PlayerOp {
  init('⚙️ INIT'),
  network('🌐 NETWORK'),
  playback('▶️ PLAYBACK'),
  state('🔄 STATE'),
  error('❌ ERROR'),
  history('💾 HISTORY'),
  ui('🎨 UI');

  final String label;
  const PlayerOp(this.label);
}

class VideoLogger {
  static void log(PlayerOp op, String message) {
    if (kDebugMode || message.contains('[PLAYER_TIMING]') || message.contains('Stream resolved in')) {
      debugPrint('[VideoPlayer] ${op.label} | $message');
    }
  }

  static void info(String message) {
    if (kDebugMode) {
      debugPrint('[VideoPlayer] ℹ️ INFO | $message');
    }
  }

  static void error(String message, [dynamic error, StackTrace? stack]) {
    if (kDebugMode) {
      debugPrint('[VideoPlayer] 🔴 ERROR | $message \n$error \n$stack');
    }
  }
}
