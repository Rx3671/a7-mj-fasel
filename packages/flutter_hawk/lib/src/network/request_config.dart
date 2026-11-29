/// Per-request configuration for [HawkFetcher].
///
/// Allows callers to customize headers, timeouts, and response handling
/// on a per-request basis without mutating the global [HawkConfig].
library;

class RequestConfig {
  /// Additional headers merged with defaults (overrides on conflict).
  final Map<String, String>? headers;

  /// Request timeout (overrides global default).
  final Duration? timeout;

  /// Referer header value.
  final String? referer;

  /// Whether to follow redirects.
  final bool followRedirects;

  /// Maximum number of redirects to follow.
  final int maxRedirects;

  /// Whether to accept compressed responses.
  final bool acceptCompression;

  /// If true, strips `X-Requested-With` header (for full HTML page fetches).
  final bool isHtmlPageFetch;

  /// Extra metadata to attach to the request.
  final Map<String, dynamic>? extra;

  const RequestConfig({
    this.headers,
    this.timeout,
    this.referer,
    this.followRedirects = true,
    this.maxRedirects = 5,
    this.acceptCompression = true,
    this.isHtmlPageFetch = true,
    this.extra,
  });

  /// Creates a copy with overridden fields.
  RequestConfig copyWith({
    Map<String, String>? headers,
    Duration? timeout,
    String? referer,
    bool? followRedirects,
    int? maxRedirects,
    bool? acceptCompression,
    bool? isHtmlPageFetch,
    Map<String, dynamic>? extra,
  }) {
    return RequestConfig(
      headers: headers ?? this.headers,
      timeout: timeout ?? this.timeout,
      referer: referer ?? this.referer,
      followRedirects: followRedirects ?? this.followRedirects,
      maxRedirects: maxRedirects ?? this.maxRedirects,
      acceptCompression: acceptCompression ?? this.acceptCompression,
      isHtmlPageFetch: isHtmlPageFetch ?? this.isHtmlPageFetch,
      extra: extra ?? this.extra,
    );
  }
}
