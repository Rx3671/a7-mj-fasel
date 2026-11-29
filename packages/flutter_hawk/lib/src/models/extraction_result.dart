/// Extraction result and pipeline stage definitions.
///
/// [ExtractionResult] is the primary output of the extraction pipeline.
/// It carries extracted data, the stage that succeeded, and metadata
/// about the extraction process.
library;

import 'media_source.dart';
import 'jw_player_config.dart';
import 'performance_metrics.dart';

/// Ordered extraction stages. The pipeline executes these in order and
/// short-circuits at the first success. Earlier stages are cheaper.
enum ExtractionStage {
  /// O(n) substring scan for known URL patterns in raw HTML.
  directStringMatch,

  /// Targeted `<script>` block extraction + regex on isolated content.
  scriptConfigExtract,

  /// JSON object discovery within script blocks.
  jsonBlobDiscovery,

  /// CSS selector queries on a fully parsed DOM tree.
  domLookup,

  /// Static analysis of JS variable assignments and expressions.
  jsAssistedEval,
}

/// Metadata about the extraction strategy that was used.
class ExtractionProfile {
  /// Which stage produced the successful result.
  final ExtractionStage successStage;

  /// How many stages were attempted.
  final int stagesAttempted;

  /// Performance timings.
  final PerformanceMetrics metrics;

  const ExtractionProfile({
    required this.successStage,
    required this.stagesAttempted,
    required this.metrics,
  });

  @override
  String toString() =>
      'ExtractionProfile(stage: $successStage, '
      'attempted: $stagesAttempted)';
}

/// The consolidated output of an extraction pipeline run.
class ExtractionResult {
  /// Which stage produced this result.
  final ExtractionStage successStage;

  /// All media sources discovered.
  final List<MediaSource> mediaSources;

  /// JWPlayer config if detected and extracted.
  final JWPlayerConfig? jwPlayerConfig;

  /// Generic key-value metadata extracted from the page.
  final Map<String, String> metadata;

  /// The extraction profile (strategy + performance data).
  final ExtractionProfile profile;

  const ExtractionResult({
    required this.successStage,
    this.mediaSources = const [],
    this.jwPlayerConfig,
    this.metadata = const {},
    required this.profile,
  });

  /// Best media source across all extraction methods.
  MediaSource? get bestSource {
    if (jwPlayerConfig != null && jwPlayerConfig!.isNotEmpty) {
      return jwPlayerConfig!.bestSource;
    }
    if (mediaSources.isNotEmpty) {
      final sorted = List<MediaSource>.from(mediaSources)
        ..sort((a, b) => b.priority.compareTo(a.priority));
      return sorted.first;
    }
    return null;
  }

  @override
  String toString() =>
      'ExtractionResult(stage: $successStage, '
      'media: ${mediaSources.length}, '
      'jw: ${jwPlayerConfig != null})';
}
