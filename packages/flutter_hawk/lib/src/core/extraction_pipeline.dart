/// Extraction pipeline — stage-by-stage executor with early exit.
///
/// Executes extraction stages in priority order. Each stage is cheaper
/// than the next. The pipeline stops at the first successful result.
library;

import '../models/extraction_result.dart';
import '../models/media_source.dart';
import '../models/jw_player_config.dart';
import '../models/performance_metrics.dart';
import '../extractors/jwplayer/jw_extractor.dart';
import '../extractors/media_extractor.dart';
import '../parser/hawk_parser.dart';
import '../parser/content_stripper.dart';
import '../js/js_analyzer.dart';
import '../utils/url_utils.dart';

/// Hints that guide the extraction strategy.
class ExtractionHints {
  /// What kind of data we're looking for.
  final ExtractionTarget target;

  /// Whether to skip DOM parsing entirely (speed optimization).
  final bool skipDomParse;

  /// Whether to try JWPlayer extraction.
  final bool tryJWPlayer;

  const ExtractionHints({
    this.target = ExtractionTarget.any,
    this.skipDomParse = false,
    this.tryJWPlayer = true,
  });
}

enum ExtractionTarget { any, mediaUrl, jwPlayerConfig, metadata }

class ExtractionPipeline {
  final JWPlayerExtractor _jwExtractor;
  final MediaExtractor _mediaExtractor;

  const ExtractionPipeline({
    JWPlayerExtractor? jwExtractor,
    MediaExtractor? mediaExtractor,
  })  : _jwExtractor = jwExtractor ?? const JWPlayerExtractor(),
        _mediaExtractor = mediaExtractor ?? const MediaExtractor();

  /// Runs the extraction pipeline on [html] with optional [hints].
  Future<ExtractionResult> run(
    String html, {
    ExtractionHints hints = const ExtractionHints(),
  }) async {
    final stopwatch = Stopwatch()..start();
    var stagesAttempted = 0;

    // Pre-process: content stripping
    final stripResult = ContentStripper.strip(html);
    final optimizedHtml = stripResult.html;

    // ── Stage 1: Direct String Match ──
    // Scan raw HTML for media URLs without any parsing.
    stagesAttempted++;
    final directSources = await _mediaExtractor.extract(optimizedHtml);
    if (directSources.isNotEmpty &&
        hints.target == ExtractionTarget.mediaUrl) {
      stopwatch.stop();
      return _buildResult(
        stage: ExtractionStage.directStringMatch,
        sources: directSources,
        stagesAttempted: stagesAttempted,
        duration: stopwatch.elapsed,
        stripResult: stripResult,
      );
    }

    // ── Stage 2: JWPlayer Fast Path ──
    JWPlayerConfig? jwConfig;
    if (hints.tryJWPlayer) {
      stagesAttempted++;
      jwConfig = await _jwExtractor.extract(optimizedHtml);
      if (jwConfig != null && jwConfig.isNotEmpty) {
        final allSources = {...directSources, ...jwConfig.allSources}.toList();
        stopwatch.stop();
        return _buildResult(
          stage: ExtractionStage.scriptConfigExtract,
          sources: allSources,
          jwConfig: jwConfig,
          stagesAttempted: stagesAttempted,
          duration: stopwatch.elapsed,
          stripResult: stripResult,
        );
      }
    }

    // ── Stage 3: JSON Blob Discovery ──
    stagesAttempted++;
    final jsonObjects = JsAnalyzer.findObjectsWithKeys(
      optimizedHtml,
      ['file', 'sources', 'src', 'url'],
      scriptMarkers: ['file', 'sources', 'src', '.m3u8', '.mp4'],
    );

    List<MediaSource> jsonSources = [];
    for (final obj in jsonObjects) {
      final file = obj['file']?.toString() ?? obj['src']?.toString();
      if (file != null && UrlUtils.isValidMediaUrl(UrlUtils.normalize(file))) {
        jsonSources.add(MediaSource(
          url: UrlUtils.normalize(file),
          type: MediaType.fromUrl(file),
          priority: 70,
        ));
      }
    }

    if (jsonSources.isNotEmpty) {
      final allSources = {...directSources, ...jsonSources}.toList()
        ..sort((a, b) => b.priority.compareTo(a.priority));
      stopwatch.stop();
      return _buildResult(
        stage: ExtractionStage.jsonBlobDiscovery,
        sources: allSources,
        jwConfig: jwConfig,
        stagesAttempted: stagesAttempted,
        duration: stopwatch.elapsed,
        stripResult: stripResult,
      );
    }

    // ── Stage 4: DOM Lookup ──
    if (!hints.skipDomParse) {
      stagesAttempted++;
      final doc = HawkParser.parse(optimizedHtml, optimize: false);

      // Look for data-url attributes on quality buttons
      final domUrls = doc.attrsOf('.hd_btn[data-url], [data-url]', 'data-url');

      // Look for video src attributes
      domUrls.addAll(doc.attrsOf('video source[src]', 'src'));
      domUrls.addAll(doc.attrsOf('video[src]', 'src'));

      final domSources = UrlUtils.toRankedSources(domUrls);
      if (domSources.isNotEmpty) {
        final allSources = {...directSources, ...domSources}.toList()
          ..sort((a, b) => b.priority.compareTo(a.priority));
        stopwatch.stop();
        return _buildResult(
          stage: ExtractionStage.domLookup,
          sources: allSources,
          jwConfig: jwConfig,
          stagesAttempted: stagesAttempted,
          duration: stopwatch.elapsed,
          stripResult: stripResult,
        );
      }
    }

    // ── Stage 5: JS-Assisted Evaluation ──
    stagesAttempted++;
    final analyses = JsAnalyzer.analyze(
      optimizedHtml,
      markers: ['file', 'src', 'url', 'source', 'stream'],
    );

    for (final analysis in analyses) {
      for (final variable in analysis.variables) {
        final val = variable.rawValue;
        if (val.contains('.m3u8') || val.contains('.mp4')) {
          // Extract the URL from the value
          final urlMatch = RegExp(r'''["']?(https?://[^"'\s]+)["']?''')
              .firstMatch(val);
          if (urlMatch != null) {
            final url = UrlUtils.normalize(urlMatch.group(1)!);
            if (UrlUtils.isValidMediaUrl(url)) {
              directSources.add(MediaSource(
                url: url,
                type: MediaType.fromUrl(url),
                priority: 50,
              ));
            }
          }
        }
      }
    }

    stopwatch.stop();

    final allSources = directSources.toSet().toList()
      ..sort((a, b) => b.priority.compareTo(a.priority));

    return _buildResult(
      stage: allSources.isNotEmpty
          ? ExtractionStage.jsAssistedEval
          : ExtractionStage.directStringMatch,
      sources: allSources,
      jwConfig: jwConfig,
      stagesAttempted: stagesAttempted,
      duration: stopwatch.elapsed,
      stripResult: stripResult,
    );
  }

  ExtractionResult _buildResult({
    required ExtractionStage stage,
    required List<MediaSource> sources,
    JWPlayerConfig? jwConfig,
    required int stagesAttempted,
    required Duration duration,
    required StripResult stripResult,
  }) {
    final metrics = PerformanceMetrics(
      totalDuration: duration,
      extractionDuration: duration,
      rawHtmlBytes: stripResult.originalSize,
      optimizedHtmlBytes: stripResult.optimizedSize,
      successStage: sources.isNotEmpty ? stage : null,
      stagesAttempted: stagesAttempted,
    );

    return ExtractionResult(
      successStage: stage,
      mediaSources: sources,
      jwPlayerConfig: jwConfig,
      profile: ExtractionProfile(
        successStage: stage,
        stagesAttempted: stagesAttempted,
        metrics: metrics,
      ),
    );
  }
}
