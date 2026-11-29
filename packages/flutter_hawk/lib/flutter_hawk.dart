/// flutter_hawk — High-Performance Web Extraction Engine for Flutter
///
/// A production-grade, multi-layer web extraction engine specialized
/// for HTML parsing, DOM traversal, JS-aware scraping, and optimized
/// JWPlayer source extraction.
///
/// ## Quick Start
///
/// ```dart
/// import 'package:flutter_hawk/flutter_hawk.dart';
///
/// final hawk = Hawk();
///
/// // Full scrape
/// final response = await hawk.scrape('https://example.com/video');
/// print(response.extraction?.mediaSources.first.url);
///
/// // JWPlayer extraction
/// final jw = await hawk.extractJWPlayer('https://example.com/player');
/// print(jw?.bestSource?.url);
///
/// // Parse + query
/// final doc = hawk.parseHtml(htmlString);
/// final titles = doc.textsOf('h2.title');
/// ```
library;

// ── Core ──
export 'src/core/hawk.dart';
export 'src/core/hawk_config.dart';
export 'src/core/extraction_pipeline.dart'
    show ExtractionHints, ExtractionTarget;

// ── Models ──
export 'src/models/scrape_response.dart';
export 'src/models/extraction_result.dart';
export 'src/models/media_source.dart';
export 'src/models/jw_player_config.dart';
export 'src/models/performance_metrics.dart';
export 'src/models/hawk_error.dart';

// ── Network ──
export 'src/network/hawk_fetcher.dart' show HawkFetcher, FetchResult;
export 'src/network/request_config.dart';
export 'src/network/retry_policy.dart';

// ── Parser ──
export 'src/parser/hawk_parser.dart';
export 'src/parser/content_stripper.dart';
export 'src/parser/script_isolator.dart';

// ── Extractors ──
export 'src/extractors/base_extractor.dart';
export 'src/extractors/media_extractor.dart';
export 'src/extractors/meta_extractor.dart';
export 'src/extractors/jwplayer/jw_extractor.dart';
export 'src/extractors/jwplayer/jw_config_parser.dart';
export 'src/extractors/jwplayer/jw_fingerprint.dart';

// ── JS Analysis ──
export 'src/js/js_analyzer.dart';
export 'src/js/json_blob_finder.dart';
export 'src/js/var_extractor.dart';

// ── Cache ──
export 'src/cache/cache_manager.dart';

// ── Utils ──
export 'src/utils/url_utils.dart';
export 'src/utils/pattern_library.dart';
export 'src/utils/extensions.dart';
