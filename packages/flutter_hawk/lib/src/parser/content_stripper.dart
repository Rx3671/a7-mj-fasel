/// Pre-parse HTML optimization via content stripping.
///
/// Removes `<style>`, `<svg>`, and HTML comments from raw HTML before
/// parsing. This can reduce document size by 40-80% for modern pages
/// that embed Base64 fonts, inline SVG icons, and verbose CSS.
///
/// **Performance rationale**: DOM parsing is O(n) with a high constant
/// factor. Halving the input size halves the parse time. Content
/// stripping is itself O(n) with a very low constant factor (regex
/// replacement), so the net effect is always positive for pages with
/// significant non-content payload.
library;

import '../utils/pattern_library.dart';

/// Result of content stripping with metrics.
class StripResult {
  /// The optimized HTML.
  final String html;

  /// Original size in bytes (UTF-16 code units).
  final int originalSize;

  /// Optimized size in bytes.
  final int optimizedSize;

  const StripResult({
    required this.html,
    required this.originalSize,
    required this.optimizedSize,
  });

  /// Bytes removed by stripping.
  int get bytesSaved => originalSize - optimizedSize;

  /// Compression ratio achieved.
  double get ratio => originalSize > 0 ? optimizedSize / originalSize : 1.0;
}

abstract final class ContentStripper {
  /// Strips non-content elements from [html].
  ///
  /// Removes:
  /// - `<style>...</style>` blocks (embedded CSS, Base64 fonts)
  /// - `<svg>...</svg>` blocks (inline vector graphics)
  /// - `<!-- ... -->` HTML comments
  ///
  /// Returns a [StripResult] with the cleaned HTML and metrics.
  static StripResult strip(String html) {
    final originalSize = html.length;

    var optimized = html;
    optimized = optimized.replaceAll(PatternLibrary.styleTag, ' ');
    optimized = optimized.replaceAll(PatternLibrary.svgTag, ' ');
    optimized = optimized.replaceAll(PatternLibrary.htmlComment, ' ');

    return StripResult(
      html: optimized,
      originalSize: originalSize,
      optimizedSize: optimized.length,
    );
  }

  /// Light strip — only removes comments (preserves styles for CSS queries).
  static StripResult stripLight(String html) {
    final originalSize = html.length;
    final optimized = html.replaceAll(PatternLibrary.htmlComment, ' ');

    return StripResult(
      html: optimized,
      originalSize: originalSize,
      optimizedSize: optimized.length,
    );
  }
}
