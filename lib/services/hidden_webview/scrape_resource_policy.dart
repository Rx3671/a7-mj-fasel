/// Resource policy for headless scraping WebViews.
///
/// Keep HTML documents, scripts, and XHR/fetch traffic; block visual or media
/// assets that the scraper never renders and does not use as source data.
class ScrapeResourcePolicy {
  const ScrapeResourcePolicy._();

  static const _blockedDestinations = {
    'image',
    'style',
    'font',
    'media',
    'video',
    'audio',
    'track',
    'object',
    'embed',
  };

  static final _assetExtension = RegExp(
    r'\.(?:css|avif|bmp|gif|jpe?g|png|webp|ico|svgz?|woff2?|ttf|otf|eot|mp4|m4v|mov|webm|m3u8|mpd|m4s|ts)(?:$|/)',
    caseSensitive: false,
  );

  /// Windows WebView2 currently exposes requests, not a resource-type enum.
  /// Fetch Metadata is the best signal where present; asset extensions provide
  /// a fallback. Ambiguous `empty` destinations (including app/player APIs) are
  /// deliberately allowed to avoid breaking extraction.
  static bool shouldBlockWindowsRequest(
    String url, {
    Map<String, String>? headers,
  }) {
    final destination = _header(headers, 'sec-fetch-dest')?.toLowerCase();
    if (destination != null && _blockedDestinations.contains(destination)) {
      return true;
    }

    final accept = _header(headers, 'accept')?.trimLeft().toLowerCase();
    if (accept != null &&
        (accept.startsWith('image/') ||
            accept.startsWith('text/css') ||
            accept.startsWith('font/') ||
            accept.startsWith('video/') ||
            accept.startsWith('audio/'))) {
      return true;
    }

    final uri = Uri.tryParse(url);
    final path = uri?.path ?? url.split('?').first;
    return _assetExtension.hasMatch(path);
  }

  static String? _header(Map<String, String>? headers, String name) {
    if (headers == null) return null;
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == name) return entry.value;
    }
    return null;
  }
}
