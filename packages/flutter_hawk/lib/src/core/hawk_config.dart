/// Global configuration for the [Hawk] library.
///
/// Configures network behavior, caching, parsing, and extraction
/// defaults. Create a custom config or use [HawkConfig.defaults].
library;

import '../network/retry_policy.dart';

class HawkConfig {
  /// Base URL prepended to relative paths.
  final String? baseUrl;

  /// Default HTTP headers sent with every request.
  final Map<String, String> defaultHeaders;

  /// User-Agent string. Rotates per platform if null.
  final String? userAgent;

  /// Whether to enable cookie persistence.
  final bool enableCookies;

  /// Default request timeout.
  final Duration requestTimeout;

  /// Connection timeout.
  final Duration connectTimeout;

  /// Retry policy for transient failures.
  final RetryPolicy retryPolicy;

  /// Whether to strip `<style>`, `<svg>`, comments before parsing.
  final bool enableContentStripping;

  /// Maximum entries in the document cache.
  final int documentCacheSize;

  /// TTL for cached documents.
  final Duration documentCacheTtl;

  /// Maximum entries in the extraction result cache.
  final int extractionCacheSize;

  /// TTL for cached extraction results.
  final Duration extractionCacheTtl;

  /// Whether to record performance metrics.
  final bool enableProfiling;

  /// Whether to print debug logs.
  final bool enableDebugLogs;

  const HawkConfig({
    this.baseUrl,
    this.defaultHeaders = const {},
    this.userAgent,
    this.enableCookies = true,
    this.requestTimeout = const Duration(seconds: 15),
    this.connectTimeout = const Duration(seconds: 8),
    this.retryPolicy = const RetryPolicy(),
    this.enableContentStripping = true,
    this.documentCacheSize = 50,
    this.documentCacheTtl = const Duration(minutes: 10),
    this.extractionCacheSize = 100,
    this.extractionCacheTtl = const Duration(minutes: 5),
    this.enableProfiling = true,
    this.enableDebugLogs = false,
  });

  /// Sensible defaults for production use.
  factory HawkConfig.defaults() => const HawkConfig();

  /// Creates a copy with overridden fields.
  HawkConfig copyWith({
    String? baseUrl,
    Map<String, String>? defaultHeaders,
    String? userAgent,
    bool? enableCookies,
    Duration? requestTimeout,
    Duration? connectTimeout,
    RetryPolicy? retryPolicy,
    bool? enableContentStripping,
    int? documentCacheSize,
    Duration? documentCacheTtl,
    int? extractionCacheSize,
    Duration? extractionCacheTtl,
    bool? enableProfiling,
    bool? enableDebugLogs,
  }) {
    return HawkConfig(
      baseUrl: baseUrl ?? this.baseUrl,
      defaultHeaders: defaultHeaders ?? this.defaultHeaders,
      userAgent: userAgent ?? this.userAgent,
      enableCookies: enableCookies ?? this.enableCookies,
      requestTimeout: requestTimeout ?? this.requestTimeout,
      connectTimeout: connectTimeout ?? this.connectTimeout,
      retryPolicy: retryPolicy ?? this.retryPolicy,
      enableContentStripping:
          enableContentStripping ?? this.enableContentStripping,
      documentCacheSize: documentCacheSize ?? this.documentCacheSize,
      documentCacheTtl: documentCacheTtl ?? this.documentCacheTtl,
      extractionCacheSize: extractionCacheSize ?? this.extractionCacheSize,
      extractionCacheTtl: extractionCacheTtl ?? this.extractionCacheTtl,
      enableProfiling: enableProfiling ?? this.enableProfiling,
      enableDebugLogs: enableDebugLogs ?? this.enableDebugLogs,
    );
  }
}
