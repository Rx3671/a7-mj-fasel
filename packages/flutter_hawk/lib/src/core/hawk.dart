/// The main [Hawk] facade — single entry point for all library operations.
///
/// Provides a clean, developer-friendly API that wraps all internal
/// complexity: fetching, parsing, extraction, caching, and profiling.
///
/// ```dart
/// final hawk = Hawk();
/// final response = await hawk.scrape('https://example.com/video');
/// print(response.extraction?.mediaSources.first.url);
/// ```
library;

import 'package:html/dom.dart' as dom;

import '../cache/cache_manager.dart';
import '../extractors/jwplayer/jw_extractor.dart';
import '../extractors/media_extractor.dart';
import '../extractors/meta_extractor.dart';
import '../models/extraction_result.dart';
import '../models/hawk_error.dart';
import '../models/jw_player_config.dart';
import '../models/media_source.dart';
import '../models/performance_metrics.dart';
import '../models/scrape_response.dart';
import '../network/hawk_fetcher.dart';
import '../network/request_config.dart';
import '../parser/content_stripper.dart';
import '../parser/hawk_parser.dart';
import 'extraction_pipeline.dart';
import 'hawk_config.dart';

class Hawk {
  /// Library configuration.
  final HawkConfig config;

  late final HawkFetcher _fetcher;
  late final ExtractionPipeline _pipeline;
  late final CacheManager<String, ScrapeResponse> _scrapeCache;
  late final CacheManager<String, ExtractionResult> _extractionCache;

  bool _initialized = false;

  Hawk({HawkConfig? config}) : config = config ?? const HawkConfig() {
    _fetcher = HawkFetcher(config: this.config);
    _pipeline = const ExtractionPipeline();
    _scrapeCache = CacheManager(
      maxSize: this.config.documentCacheSize,
      ttl: this.config.documentCacheTtl,
    );
    _extractionCache = CacheManager(
      maxSize: this.config.extractionCacheSize,
      ttl: this.config.extractionCacheTtl,
    );
  }

  /// Creates a Hawk instance that shares a [HawkFetcher] (for connection reuse).
  Hawk.withFetcher({
    required HawkFetcher fetcher,
    HawkConfig? config,
  }) : config = config ?? const HawkConfig() {
    _fetcher = fetcher;
    _pipeline = const ExtractionPipeline();
    _scrapeCache = CacheManager(
      maxSize: this.config.documentCacheSize,
      ttl: this.config.documentCacheTtl,
    );
    _extractionCache = CacheManager(
      maxSize: this.config.extractionCacheSize,
      ttl: this.config.extractionCacheTtl,
    );
  }

  Future<void> _ensureInit() async {
    if (!_initialized) {
      await _fetcher.init();
      _initialized = true;
    }
  }

  // ════════════════════════════════════════════════════════════
  // FETCH
  // ════════════════════════════════════════════════════════════

  /// Fetches raw HTML from [url].
  Future<String> fetchHtml(String url, {RequestConfig? request}) async {
    await _ensureInit();
    final result = await _fetcher.fetch(url, request: request);
    return result.body;
  }

  // ════════════════════════════════════════════════════════════
  // PARSE
  // ════════════════════════════════════════════════════════════

  /// Parses an HTML string into a traversable [HawkDocument].
  HawkDocument parseHtml(String html, {bool optimize = true}) {
    return HawkParser.parse(html, optimize: optimize);
  }

  // ════════════════════════════════════════════════════════════
  // QUERY
  // ════════════════════════════════════════════════════════════

  /// Finds the first element matching [selector] in [doc].
  dom.Element? querySelector(HawkDocument doc, String selector) =>
      doc.querySelector(selector);

  /// Finds all elements matching [selector] in [doc].
  List<dom.Element> querySelectorAll(HawkDocument doc, String selector) =>
      doc.querySelectorAll(selector);

  /// Extracts text from a [node].
  String? extractText(dom.Element node) {
    final text = node.text.trim();
    return text.isEmpty ? null : text;
  }

  /// Extracts a single [attribute] from a [node].
  String? extractAttribute(dom.Element node, String attribute) =>
      node.attributes[attribute];

  /// Extracts all attributes from a [node].
  Map<String, String> extractAttributes(dom.Element node) =>
      Map<String, String>.from(node.attributes);

  // ════════════════════════════════════════════════════════════
  // SCRAPE (Fetch + Parse + Extract)
  // ════════════════════════════════════════════════════════════

  /// Full scrape: fetch → parse → extract → cache.
  ///
  /// This is the primary high-level API. Returns a [ScrapeResponse]
  /// containing the raw HTML, parsed document, extraction results,
  /// performance metrics, and any errors.
  Future<ScrapeResponse> scrape(
    String url, {
    RequestConfig? request,
    ExtractionHints? hints,
  }) async {
    // Check cache first
    final cached = _scrapeCache.get(url);
    if (cached != null) {
      return ScrapeResponse(
        url: url,
        rawHtml: cached.rawHtml,
        document: cached.document,
        extraction: cached.extraction,
        metrics: PerformanceMetrics(
          totalDuration: Duration.zero,
          rawHtmlBytes: cached.rawHtml.length,
          optimizedHtmlBytes: cached.rawHtml.length,
          cacheHit: true,
        ),
      );
    }

    final totalStopwatch = Stopwatch()..start();

    try {
      await _ensureInit();

      // Fetch
      final fetchStopwatch = Stopwatch()..start();
      final fetchResult = await _fetcher.fetch(url, request: request);
      fetchStopwatch.stop();
      final rawHtml = fetchResult.body;

      // Extract (includes parsing internally)
      final extractStopwatch = Stopwatch()..start();
      final extraction = await _pipeline.run(
        rawHtml,
        hints: hints ?? const ExtractionHints(),
      );
      extractStopwatch.stop();

      // Optionally parse the full DOM
      final parseStopwatch = Stopwatch()..start();
      final doc = HawkParser.parse(rawHtml,
          optimize: config.enableContentStripping);
      parseStopwatch.stop();

      totalStopwatch.stop();

      final stripResult = config.enableContentStripping
          ? ContentStripper.strip(rawHtml)
          : null;

      final response = ScrapeResponse(
        url: url,
        rawHtml: rawHtml,
        document: doc.document,
        extraction: extraction,
        metrics: PerformanceMetrics(
          totalDuration: totalStopwatch.elapsed,
          fetchDuration: fetchStopwatch.elapsed,
          parseDuration: parseStopwatch.elapsed,
          extractionDuration: extractStopwatch.elapsed,
          rawHtmlBytes: rawHtml.length,
          optimizedHtmlBytes: stripResult?.optimizedSize ?? rawHtml.length,
          successStage: extraction.successStage,
          stagesAttempted: extraction.profile.stagesAttempted,
        ),
      );

      // Cache successful results
      _scrapeCache.put(url, response);
      return response;
    } on HawkError catch (e) {
      totalStopwatch.stop();
      return ScrapeResponse(
        url: url,
        metrics: PerformanceMetrics(totalDuration: totalStopwatch.elapsed),
        error: e,
      );
    } catch (e) {
      totalStopwatch.stop();
      return ScrapeResponse(
        url: url,
        metrics: PerformanceMetrics(totalDuration: totalStopwatch.elapsed),
        error: NetworkError('Unexpected error: $e', cause: e),
      );
    }
  }

  // ════════════════════════════════════════════════════════════
  // SPECIALIZED EXTRACTION
  // ════════════════════════════════════════════════════════════

  /// Extracts JWPlayer configuration from a URL or HTML string.
  ///
  /// Uses the optimized 5-phase JWPlayer extraction pipeline.
  /// Pass [isHtml] = true if [urlOrHtml] is raw HTML.
  Future<JWPlayerConfig?> extractJWPlayer(
    String urlOrHtml, {
    bool isHtml = false,
  }) async {
    final html = isHtml ? urlOrHtml : await fetchHtml(urlOrHtml);
    const extractor = JWPlayerExtractor();
    return extractor.extract(html);
  }

  /// Extracts all media sources from a URL or HTML string.
  Future<List<MediaSource>> extractMedia(
    String urlOrHtml, {
    bool isHtml = false,
  }) async {
    final html = isHtml ? urlOrHtml : await fetchHtml(urlOrHtml);
    const extractor = MediaExtractor();
    return extractor.extract(html);
  }

  /// Extracts page metadata (title, OpenGraph, etc.).
  Future<PageMetadata> extractMeta(
    String urlOrHtml, {
    bool isHtml = false,
  }) async {
    final html = isHtml ? urlOrHtml : await fetchHtml(urlOrHtml);
    const extractor = MetaExtractor();
    return extractor.extract(html);
  }

  /// Smart extraction: auto-selects the best strategy and returns
  /// a comprehensive [ExtractionResult].
  ///
  /// This is the most intelligent API — it scans the content,
  /// detects patterns, and runs the cheapest effective strategy.
  Future<ExtractionResult> smartExtract(
    String urlOrHtml, {
    bool isHtml = false,
    ExtractionHints? hints,
  }) async {
    // Check extraction cache
    final cacheKey = isHtml
        ? urlOrHtml.hashCode.toString()
        : urlOrHtml;
    final cached = _extractionCache.get(cacheKey);
    if (cached != null) return cached;

    final html = isHtml ? urlOrHtml : await fetchHtml(urlOrHtml);
    final result = await _pipeline.run(
      html,
      hints: hints ?? const ExtractionHints(),
    );

    _extractionCache.put(cacheKey, result);
    return result;
  }

  // ════════════════════════════════════════════════════════════
  // CACHE MANAGEMENT
  // ════════════════════════════════════════════════════════════

  /// Clears all caches.
  void clearCache() {
    _scrapeCache.clear();
    _extractionCache.clear();
  }

  /// Invalidates cache for a specific URL.
  void invalidateCache(String url) {
    _scrapeCache.remove(url);
    _extractionCache.remove(url);
  }

  /// Returns cache statistics.
  Map<String, dynamic> get cacheStats => {
        'scrapeCache': _scrapeCache.toString(),
        'extractionCache': _extractionCache.toString(),
      };

  // ════════════════════════════════════════════════════════════
  // DIRECT FETCHER ACCESS
  // ════════════════════════════════════════════════════════════

  /// Direct access to the underlying [HawkFetcher].
  HawkFetcher get fetcher => _fetcher;

  /// Releases all resources.
  void dispose() {
    _fetcher.dispose();
    _scrapeCache.clear();
    _extractionCache.clear();
  }
}
