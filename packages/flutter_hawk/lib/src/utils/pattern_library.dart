/// Pre-compiled regex library used across the extraction pipeline.
///
/// All patterns are compiled once as `static final` to avoid repeated
/// compilation overhead. Grouped by usage domain for discoverability.
library;

abstract final class PatternLibrary {
  // ──────────────────────────────────────────────
  // HTML Structure Patterns
  // ──────────────────────────────────────────────

  /// Matches `<script>...</script>` blocks (including multiline content).
  static final scriptTag = RegExp(
    r'<script[^>]*>(.*?)</script>',
    dotAll: true,
    caseSensitive: false,
  );

  /// Matches `<style>...</style>` blocks.
  static final styleTag = RegExp(
    r'<style[^>]*>.*?</style>',
    dotAll: true,
    caseSensitive: false,
  );

  /// Matches `<svg>...</svg>` blocks.
  static final svgTag = RegExp(
    r'<svg[^>]*>.*?</svg>',
    dotAll: true,
    caseSensitive: false,
  );

  /// Matches HTML comments `<!-- ... -->`.
  static final htmlComment = RegExp(
    r'<!--.*?-->',
    dotAll: true,
    caseSensitive: false,
  );

  // ──────────────────────────────────────────────
  // Media URL Extraction Patterns
  // ──────────────────────────────────────────────

  /// Matches M3U8 URLs in JS property assignments.
  static final m3u8InProperty = RegExp(
    r'''(?:file|src|source)["']?\s*:\s*["']([^"']+?\.m3u8[^"']*)["']''',
    caseSensitive: false,
  );

  /// Matches MP4 URLs in JS property assignments.
  static final mp4InProperty = RegExp(
    r'''(?:file|src|source)["']?\s*:\s*["']([^"']+?\.mp4[^"']*)["']''',
    caseSensitive: false,
  );

  /// Matches M3U8 URLs anywhere (global fallback with escaped slashes).
  static final m3u8Global = RegExp(
    r'''(?:file|src|source|url)(?:\\|)["']?\s*:\s*(?:\\|)["'](https?://[^"'\\]+?\.m3u8[^"'\\]*)''',
    caseSensitive: false,
  );

  /// Matches any direct M3U8 URL in text.
  static final m3u8Direct = RegExp(
    r'''(https?://[^"'\s<>]+?\.m3u8[^"'\s<>]*)''',
    caseSensitive: false,
  );

  /// Matches any direct MP4 URL in text.
  static final mp4Direct = RegExp(
    r'''(https?://[^"'\s<>]+?\.mp4[^"'\s<>]*)''',
    caseSensitive: false,
  );

  // ──────────────────────────────────────────────
  // HTML Element Patterns
  // ──────────────────────────────────────────────

  /// Matches elements with `hd_btn` in their class.
  static final hdBtnTag = RegExp(
    r'<[^>]+hd_btn[^>]+>',
    caseSensitive: false,
  );

  /// Extracts `data-url` attribute value.
  static final dataUrlAttr = RegExp(
    r'''data-url\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );

  /// Extracts `class` attribute value.
  static final classAttr = RegExp(
    r'''class\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );

  // ──────────────────────────────────────────────
  // JWPlayer Patterns
  // ──────────────────────────────────────────────

  /// Matches `jwplayer(...).setup(` call.
  static final jwPlayerSetup = RegExp(
    r'jwplayer\s*\([^)]*\)\s*\.\s*setup\s*\(',
    caseSensitive: false,
  );

  /// Matches `playerInstance.setup(` pattern.
  static final playerSetup = RegExp(
    r'(\w+)\s*\.\s*setup\s*\(',
    caseSensitive: false,
  );

  /// Matches `sources:` or `"sources":` property.
  static final sourcesProperty = RegExp(
    r'''["']?sources["']?\s*:\s*\[''',
    caseSensitive: false,
  );

  /// Matches `playlist:` or `"playlist":` property.
  static final playlistProperty = RegExp(
    r'''["']?playlist["']?\s*:\s*\[''',
    caseSensitive: false,
  );

  /// Matches `file:` or `"file":` property with a URL value.
  static final fileProperty = RegExp(
    r'''["']?file["']?\s*:\s*["']([^"']+)["']''',
    caseSensitive: false,
  );

  /// Matches `image:` or `"image":` property.
  static final imageProperty = RegExp(
    r'''["']?image["']?\s*:\s*["']([^"']+)["']''',
    caseSensitive: false,
  );

  /// Matches `title:` or `"title":` property.
  static final titleProperty = RegExp(
    r'''["']?title["']?\s*:\s*["']([^"']+)["']''',
    caseSensitive: false,
  );

  /// Matches `tracks:` or `"tracks":` property.
  static final tracksProperty = RegExp(
    r'''["']?tracks["']?\s*:\s*\[''',
    caseSensitive: false,
  );

  /// Matches `kind:` with a value (for track classification).
  static final trackKindProperty = RegExp(
    r'''["']?kind["']?\s*:\s*["']([^"']+)["']''',
    caseSensitive: false,
  );

  /// Matches `label:` with a value (for track label).
  static final trackLabelProperty = RegExp(
    r'''["']?label["']?\s*:\s*["']([^"']+)["']''',
    caseSensitive: false,
  );

  // ──────────────────────────────────────────────
  // JS Analysis Patterns
  // ──────────────────────────────────────────────

  /// Matches a playback ID in script content.
  static final playbackId = RegExp(
    r'''playback["']?\s*[:=]\s*["']([a-f0-9-]+)["']''',
    caseSensitive: false,
  );

  /// Matches `var name = value;` assignments.
  static final varAssignment = RegExp(
    r'''(?:var|let|const)\s+(\w+)\s*=\s*(.+?)(?:;|$)''',
    caseSensitive: false,
    multiLine: true,
  );

  /// Matches JSON-like object literals: `{...}`.
  static final jsonObject = RegExp(
    r'\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\}',
    dotAll: true,
  );

  // ──────────────────────────────────────────────
  // Misc Patterns
  // ──────────────────────────────────────────────

  /// Matches CSS `url(...)` values.
  static final cssUrl = RegExp(r'''url\(['"]?(.*?)['"]?\)''');

  /// Matches size strings like "1.2 GB", "500 MB".
  static final fileSize = RegExp(
    r'\b(\d+(?:\.\d+)?\s*(?:MB|GB|KB))\b',
    caseSensitive: false,
  );

  /// Matches MP4 filename at end of URL path.
  static final mp4Filename = RegExp(r'[^/]+\.mp4$');

  /// Matches `width: N%` in CSS style attributes.
  static final widthPercent = RegExp(r'width\s*:\s*(\d+)%');
}
