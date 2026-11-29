/// Static JavaScript analysis for extraction purposes.
///
/// Combines [ScriptIsolator], [JsonBlobFinder], and [VarExtractor]
/// into a unified analysis API for discovering structured data
/// within inline JavaScript.
library;

import '../parser/script_isolator.dart';
import 'json_blob_finder.dart';
import 'var_extractor.dart';

/// Result of analyzing a script block.
class ScriptAnalysis {
  /// The original script content.
  final String content;

  /// All JSON-like objects found in the script.
  final List<Map<String, dynamic>> jsonObjects;

  /// All variable assignments found.
  final List<JsVariable> variables;

  /// Whether a playback ID was found.
  final String? playbackId;

  const ScriptAnalysis({
    required this.content,
    this.jsonObjects = const [],
    this.variables = const [],
    this.playbackId,
  });

  bool get hasJsonObjects => jsonObjects.isNotEmpty;
  bool get hasVariables => variables.isNotEmpty;
  bool get hasPlaybackId => playbackId != null;
}

abstract final class JsAnalyzer {
  /// Performs a comprehensive analysis of inline scripts in [html].
  ///
  /// 1. Isolates inline `<script>` blocks
  /// 2. Extracts JSON objects from each script
  /// 3. Extracts variable assignments
  /// 4. Looks for playback IDs
  ///
  /// If [markers] are provided, only scripts containing those markers
  /// are analyzed (optimization: reduces analysis scope).
  static List<ScriptAnalysis> analyze(
    String html, {
    List<String>? markers,
  }) {
    final scripts = markers != null
        ? ScriptIsolator.extractRelevant(html, markers)
        : ScriptIsolator.extractInline(html);

    return scripts.map((block) {
      return ScriptAnalysis(
        content: block.content,
        jsonObjects: JsonBlobFinder.findObjects(block.content),
        variables: VarExtractor.extractAssignments(block.content),
        playbackId: VarExtractor.extractPlaybackId(block.content),
      );
    }).toList();
  }

  /// Finds all JSON objects across all scripts that contain the given [keys].
  static List<Map<String, dynamic>> findObjectsWithKeys(
    String html,
    List<String> keys, {
    List<String>? scriptMarkers,
  }) {
    final scripts = scriptMarkers != null
        ? ScriptIsolator.extractRelevantContent(html, scriptMarkers)
        : ScriptIsolator.extractInline(html)
            .map((b) => b.content)
            .join('\n');

    return JsonBlobFinder.findObjects(scripts, requiredKeys: keys);
  }

  /// Extracts a specific variable value from all inline scripts.
  static String? findVariable(String html, String varName) {
    for (final block in ScriptIsolator.extractInline(html)) {
      final value = VarExtractor.extractVariable(block.content, varName);
      if (value != null) return value;
    }
    return null;
  }

  /// Extracts a specific property value from all inline scripts.
  static String? findProperty(String html, String propName) {
    for (final block in ScriptIsolator.extractInline(html)) {
      final value = VarExtractor.extractPropertyValue(
        block.content,
        propName,
      );
      if (value != null) return value;
    }
    return null;
  }
}
