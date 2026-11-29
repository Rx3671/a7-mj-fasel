/// Dart extension methods for cleaner extraction code.
library;

/// String extensions for common scraping operations.
extension HawkStringExtensions on String {
  /// Whether this string contains any of the given [markers].
  bool containsAny(Iterable<String> markers) {
    for (final m in markers) {
      if (contains(m)) return true;
    }
    return false;
  }

  /// Whether this string contains all of the given [markers].
  bool containsAll(Iterable<String> markers) {
    for (final m in markers) {
      if (!contains(m)) return false;
    }
    return true;
  }

  /// Returns the substring between [start] and [end] markers, or null.
  String? substringBetween(String start, String end) {
    final startIdx = indexOf(start);
    if (startIdx == -1) return null;
    final contentStart = startIdx + start.length;
    final endIdx = indexOf(end, contentStart);
    if (endIdx == -1) return null;
    return substring(contentStart, endIdx);
  }

  /// Removes all HTML tags from this string.
  String stripHtmlTags() {
    return replaceAll(RegExp(r'<[^>]+>'), '').trim();
  }

  /// Cleans up extracted text: collapses whitespace, trims.
  String cleanText() {
    return replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Decodes common HTML entities.
  String decodeHtmlEntities() {
    return replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&#x27;', "'")
        .replaceAll('&#x2F;', '/');
  }
}

/// Nullable string extensions.
extension HawkNullableStringExtensions on String? {
  /// Returns this string if it's non-null and non-empty, otherwise null.
  String? get nonEmpty {
    if (this == null || this!.isEmpty) return null;
    return this;
  }
}
