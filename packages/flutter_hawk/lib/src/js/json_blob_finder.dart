/// JSON object discovery within raw JavaScript text.
///
/// Finds JSON-like object literals in script content by detecting
/// opening braces and using a lightweight state machine to match
/// the closing brace, handling nested objects and string literals.
///
/// **Performance rationale**: This avoids full JS parsing. The brace-
/// matching state machine is O(n) with O(1) space, compared to a
/// JS parser which is O(n) with O(n) space and much higher constants.
library;

import 'dart:convert';

abstract final class JsonBlobFinder {
  /// Finds all JSON-like object literals in [text] that contain
  /// at least one of the given [requiredKeys].
  ///
  /// Returns a list of parsed maps. Invalid JSON blobs are skipped.
  static List<Map<String, dynamic>> findObjects(
    String text, {
    List<String>? requiredKeys,
  }) {
    final results = <Map<String, dynamic>>[];
    final blobs = _extractBracedBlocks(text);

    for (final blob in blobs) {
      // Try JSON parse first (fastest path)
      final parsed = _tryParseJson(blob);
      if (parsed != null) {
        if (requiredKeys == null || _hasAnyKey(parsed, requiredKeys)) {
          results.add(parsed);
        }
        continue;
      }

      // Try normalizing JS object literal to JSON
      final normalized = _normalizeJsObject(blob);
      if (normalized != null) {
        final parsedNorm = _tryParseJson(normalized);
        if (parsedNorm != null) {
          if (requiredKeys == null || _hasAnyKey(parsedNorm, requiredKeys)) {
            results.add(parsedNorm);
          }
        }
      }
    }

    return results;
  }

  /// Finds the first JSON object containing any of [requiredKeys].
  static Map<String, dynamic>? findFirst(
    String text, {
    List<String>? requiredKeys,
  }) {
    final results = findObjects(text, requiredKeys: requiredKeys);
    return results.isNotEmpty ? results.first : null;
  }

  /// Extracts brace-delimited blocks `{...}` from [text].
  ///
  /// Uses a lightweight state machine that tracks:
  /// - Brace depth (increment on `{`, decrement on `}`)
  /// - String context (prevents counting braces inside strings)
  /// - Escape sequences (prevents `\"` from ending a string)
  static List<String> _extractBracedBlocks(String text) {
    final blocks = <String>[];
    var i = 0;

    while (i < text.length) {
      if (text[i] == '{') {
        final block = _matchBracedBlock(text, i);
        if (block != null) {
          // Only keep blocks that look like objects (contain colons)
          if (block.contains(':')) {
            blocks.add(block);
          }
          i += block.length;
          continue;
        }
      }
      i++;
    }

    return blocks;
  }

  /// Matches a complete `{...}` block starting at [start].
  /// Returns null if braces are unbalanced.
  static String? _matchBracedBlock(String text, int start) {
    if (start >= text.length || text[start] != '{') return null;

    var depth = 0;
    var inString = false;
    String? stringChar;
    var escaped = false;

    for (var i = start; i < text.length; i++) {
      final c = text[i];

      if (escaped) {
        escaped = false;
        continue;
      }

      if (c == '\\') {
        escaped = true;
        continue;
      }

      if (inString) {
        if (c == stringChar) {
          inString = false;
          stringChar = null;
        }
        continue;
      }

      if (c == '"' || c == "'" || c == '`') {
        inString = true;
        stringChar = c;
        continue;
      }

      if (c == '{') {
        depth++;
      } else if (c == '}') {
        depth--;
        if (depth == 0) {
          return text.substring(start, i + 1);
        }
      }
    }

    return null; // Unbalanced
  }

  /// Attempts to parse [text] as JSON, returns null on failure.
  static Map<String, dynamic>? _tryParseJson(String text) {
    try {
      final result = json.decode(text);
      if (result is Map<String, dynamic>) return result;
    } catch (_) {}
    return null;
  }

  /// Normalizes a JS object literal to valid JSON:
  /// - Quotes unquoted keys
  /// - Converts single quotes to double quotes
  /// - Removes trailing commas
  /// - Strips JS comments
  static String? _normalizeJsObject(String text) {
    try {
      var normalized = text;

      // Remove JS line comments
      normalized = normalized.replaceAll(
        RegExp(r'//[^\n]*'),
        '',
      );

      // Remove JS block comments
      normalized = normalized.replaceAll(
        RegExp(r'/\*.*?\*/', dotAll: true),
        '',
      );

      // Quote unquoted keys: `key:` → `"key":`
      normalized = normalized.replaceAllMapped(
        RegExp(r'(?<=[\{,]\s*)(\w+)\s*:'),
        (m) => '"${m.group(1)}":',
      );

      // Convert single quotes to double quotes (simple heuristic)
      normalized = normalized.replaceAllMapped(
        RegExp(r"'([^'\\]*(?:\\.[^'\\]*)*)'"),
        (m) => '"${m.group(1)}"',
      );

      // Remove trailing commas before } or ]
      normalized = normalized.replaceAll(
        RegExp(r',\s*([}\]])'),
        r'\1',
      );

      return normalized;
    } catch (_) {
      return null;
    }
  }

  /// Whether [map] contains any of the given [keys].
  static bool _hasAnyKey(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      if (map.containsKey(key)) return true;
    }
    return false;
  }
}
