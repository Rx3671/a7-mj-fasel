/// Variable and assignment extraction from JavaScript code.
///
/// Statically analyzes script content to extract variable assignments,
/// function call arguments, and inline config objects without executing
/// any JavaScript.
library;

import '../utils/pattern_library.dart';

/// A discovered variable assignment in script content.
class JsVariable {
  /// Variable name (e.g., "config", "playerOptions").
  final String name;

  /// Raw value string (may be JSON, a URL, or a primitive).
  final String rawValue;

  const JsVariable({required this.name, required this.rawValue});

  @override
  String toString() => 'JsVariable($name = ${rawValue.length > 50 ? "${rawValue.substring(0, 50)}..." : rawValue})';
}

abstract final class VarExtractor {
  /// Extracts all `var/let/const name = value;` assignments from [script].
  static List<JsVariable> extractAssignments(String script) {
    final results = <JsVariable>[];

    for (final match in PatternLibrary.varAssignment.allMatches(script)) {
      final name = match.group(1);
      final value = match.group(2)?.trim();
      if (name != null && value != null && value.isNotEmpty) {
        results.add(JsVariable(name: name, rawValue: value));
      }
    }

    return results;
  }

  /// Extracts the value of a specific variable by [name].
  static String? extractVariable(String script, String name) {
    final pattern = RegExp(
      '(?:var|let|const)\\s+$name\\s*=\\s*(.+?)(?:;|\$)',
      caseSensitive: false,
      multiLine: true,
    );
    final match = pattern.firstMatch(script);
    return match?.group(1)?.trim();
  }

  /// Extracts string values assigned to a property [name].
  /// Handles both `name: "value"` and `name = "value"` patterns.
  static String? extractPropertyValue(String script, String name) {
    final pattern = RegExp(
      '''(?:["']?$name["']?\\s*[:=]\\s*["']([^"']+)["'])''',
      caseSensitive: false,
    );
    final match = pattern.firstMatch(script);
    return match?.group(1);
  }

  /// Extracts all property values for a given [name] across all scripts.
  static List<String> extractAllPropertyValues(
    String script,
    String name,
  ) {
    final pattern = RegExp(
      '''(?:["']?$name["']?\\s*[:=]\\s*["']([^"']+)["'])''',
      caseSensitive: false,
    );
    return pattern
        .allMatches(script)
        .map((m) => m.group(1))
        .whereType<String>()
        .toList();
  }

  /// Extracts the argument of a function call like `functionName(arg)`.
  static String? extractFunctionArg(String script, String functionName) {
    final pattern = RegExp(
      '$functionName\\s*\\(\\s*(.+?)\\s*\\)',
      caseSensitive: false,
      dotAll: true,
    );
    final match = pattern.firstMatch(script);
    return match?.group(1)?.trim();
  }

  /// Extracts a playback ID from script content.
  static String? extractPlaybackId(String script) {
    final match = PatternLibrary.playbackId.firstMatch(script);
    return match?.group(1);
  }
}
