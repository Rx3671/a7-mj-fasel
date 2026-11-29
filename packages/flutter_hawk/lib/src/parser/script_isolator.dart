/// Isolates and filters `<script>` blocks from raw HTML.
///
/// This is a critical optimization layer. Instead of parsing the entire
/// DOM to find scripts, we extract `<script>` contents directly from
/// raw HTML using a pre-compiled regex. This is significantly faster
/// for pages where we only need to analyze JS content.
///
/// **Performance rationale**: A typical page is ~200KB. Its `<script>`
/// blocks are typically ~5-20KB. By isolating scripts first, we reduce
/// the regex working set by 90-97%, making subsequent pattern matching
/// proportionally faster.
library;

import '../utils/pattern_library.dart';

/// A single isolated script block.
class ScriptBlock {
  /// The raw text content of the script (without `<script>` tags).
  final String content;

  /// The index of this script in the document (0-based).
  final int index;

  /// Whether this script has a `src` attribute (external script).
  final bool isExternal;

  /// The `src` attribute value (for external scripts).
  final String? src;

  const ScriptBlock({
    required this.content,
    required this.index,
    this.isExternal = false,
    this.src,
  });

  @override
  String toString() => 'ScriptBlock(#$index, '
      '${isExternal ? "external: $src" : "${content.length} chars"})';
}

abstract final class ScriptIsolator {
  /// Regex to detect external script `src` attribute.
  static final _srcAttr = RegExp(
    r'''src\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );

  /// Extracts all `<script>` blocks from [html].
  ///
  /// Returns both inline scripts (with content) and external scripts
  /// (with src URL). Inline scripts are what we analyze; external
  /// scripts are provided for completeness.
  static List<ScriptBlock> extractAll(String html) {
    final blocks = <ScriptBlock>[];
    var index = 0;

    for (final match in PatternLibrary.scriptTag.allMatches(html)) {
      final fullTag = match.group(0) ?? '';
      final content = match.group(1) ?? '';

      // Check if it's an external script
      final srcMatch = _srcAttr.firstMatch(fullTag);
      final isExternal = srcMatch != null;

      blocks.add(ScriptBlock(
        content: content.trim(),
        index: index++,
        isExternal: isExternal,
        src: srcMatch?.group(1),
      ));
    }

    return blocks;
  }

  /// Extracts only inline (non-external) scripts with non-empty content.
  static List<ScriptBlock> extractInline(String html) {
    return extractAll(html)
        .where((b) => !b.isExternal && b.content.isNotEmpty)
        .toList();
  }

  /// Extracts scripts whose content contains ANY of the given [markers].
  ///
  /// This is the key optimization method: instead of analyzing all scripts,
  /// we only analyze those that contain relevant keywords like "jwplayer",
  /// "sources", "playlist", etc.
  ///
  /// **Complexity**: O(s × m) where s = number of scripts, m = number of
  /// markers. Since both are typically small (s < 20, m < 10), this is
  /// effectively O(1) compared to the O(n) of full-document processing.
  static List<ScriptBlock> extractRelevant(
    String html,
    List<String> markers,
  ) {
    return extractInline(html).where((block) {
      for (final marker in markers) {
        if (block.content.contains(marker)) return true;
      }
      return false;
    }).toList();
  }

  /// Extracts the concatenated content of all relevant scripts.
  ///
  /// Useful when you want to run regex across all relevant scripts
  /// at once without iterating.
  static String extractRelevantContent(
    String html,
    List<String> markers,
  ) {
    final blocks = extractRelevant(html, markers);
    if (blocks.isEmpty) return '';
    if (blocks.length == 1) return blocks.first.content;
    return blocks.map((b) => b.content).join('\n');
  }
}
