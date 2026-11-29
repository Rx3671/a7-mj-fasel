/// Top-level response wrapper for a full scrape operation.
///
/// Encapsulates the raw HTML, optional parsed document, extraction
/// results, performance metrics, and any error that occurred.
library;

import 'package:html/dom.dart' as dom;

import 'extraction_result.dart';
import 'hawk_error.dart';
import 'performance_metrics.dart';

/// The result of a [Hawk.scrape] call.
class ScrapeResponse {
  /// The URL that was scraped.
  final String url;

  /// Raw HTML body returned by the server.
  final String rawHtml;

  /// Parsed DOM document (null if parsing was skipped or failed).
  final dom.Document? document;

  /// Extraction results (null if extraction was not attempted or failed).
  final ExtractionResult? extraction;

  /// Performance timing data for this operation.
  final PerformanceMetrics metrics;

  /// Structured error (null on success).
  final HawkError? error;

  const ScrapeResponse({
    required this.url,
    this.rawHtml = '',
    this.document,
    this.extraction,
    required this.metrics,
    this.error,
  });

  /// Whether the scrape succeeded without errors.
  bool get isSuccess => error == null;

  /// Whether any media sources were extracted.
  bool get hasMedia =>
      extraction != null && extraction!.mediaSources.isNotEmpty;

  /// Whether a JWPlayer configuration was found.
  bool get hasJWPlayer =>
      extraction?.jwPlayerConfig != null &&
      extraction!.jwPlayerConfig!.isNotEmpty;

  @override
  String toString() =>
      'ScrapeResponse(url: $url, success: $isSuccess, '
      'media: ${extraction?.mediaSources.length ?? 0})';
}
