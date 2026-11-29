import 'package:flutter/foundation.dart';

/// Centralized Logger utility to standardize console logging across the app.
/// 
/// Helps developers monitor app behaviors, errors, and background services
/// in a structured, neat format instead of relying on random or informal debug prints.
class AppLogger {
  /// Log general information (e.g., service init, page navigation, fetch status)
  static void info(String tag, String message) {
    if (kDebugMode) {
      debugPrint('[INFO][$tag] $message');
    }
  }

  /// Log debug/development detailed values (disabled by default to prevent console noise)
  static void debug(String tag, String message) {
    // Disabled to avoid console clutter. Un-comment if verbose logging is needed.
    // if (kDebugMode) {
    //   debugPrint('[DEBUG][$tag] $message');
    // }
  }

  /// Log warnings that don't crash the app but need attention (e.g., slow networks, cache fallbacks)
  static void warning(String tag, String message) {
    if (kDebugMode) {
      debugPrint('[WARN][$tag] $message');
    }
  }

  /// Log errors along with details and optional stack trace
  static void error(String tag, String message, [dynamic error, StackTrace? stack]) {
    if (kDebugMode) {
      final errorPart = error != null ? '\nError: $error' : '';
      final stackPart = stack != null ? '\nStackTrace:\n$stack' : '';
      debugPrint('[ERROR][$tag] $message$errorPart$stackPart');
    }
  }
}
