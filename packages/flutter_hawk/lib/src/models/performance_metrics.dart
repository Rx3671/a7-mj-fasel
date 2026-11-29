/// Timing and diagnostic data captured during an extraction workflow.
///
/// Every [ScrapeResponse] includes a [PerformanceMetrics] instance so
/// callers can profile extraction pipelines in production.
library;

import 'extraction_result.dart';

class PerformanceMetrics {
  /// Wall-clock time for the entire scrape/extract operation.
  final Duration totalDuration;

  /// Time spent on the network fetch (null if HTML was provided directly).
  final Duration? fetchDuration;

  /// Time spent parsing HTML into a document model.
  final Duration? parseDuration;

  /// Time spent running the extraction pipeline.
  final Duration? extractionDuration;

  /// Size of the raw HTML before content stripping.
  final int rawHtmlBytes;

  /// Size of the HTML after content stripping (styles, SVGs, comments removed).
  final int optimizedHtmlBytes;

  /// Which extraction stage produced the successful result (null if failed).
  final ExtractionStage? successStage;

  /// How many stages were attempted before success or exhaustion.
  final int stagesAttempted;

  /// Whether the result was served from cache.
  final bool cacheHit;

  const PerformanceMetrics({
    required this.totalDuration,
    this.fetchDuration,
    this.parseDuration,
    this.extractionDuration,
    this.rawHtmlBytes = 0,
    this.optimizedHtmlBytes = 0,
    this.successStage,
    this.stagesAttempted = 0,
    this.cacheHit = false,
  });

  /// Bytes saved by content stripping.
  int get bytesSaved => rawHtmlBytes - optimizedHtmlBytes;

  /// Compression ratio achieved by content stripping.
  double get stripRatio =>
      rawHtmlBytes > 0 ? optimizedHtmlBytes / rawHtmlBytes : 1.0;

  @override
  String toString() => 'PerformanceMetrics('
      'total: ${totalDuration.inMilliseconds}ms, '
      'fetch: ${fetchDuration?.inMilliseconds ?? "-"}ms, '
      'parse: ${parseDuration?.inMilliseconds ?? "-"}ms, '
      'extract: ${extractionDuration?.inMilliseconds ?? "-"}ms, '
      'stage: $successStage, '
      'stripped: ${bytesSaved}B, '
      'cache: $cacheHit)';
}
