/// Base extractor interface for all extraction modules.
///
/// All specialized extractors (JWPlayer, Media, Form, Meta) implement
/// this interface so they can be composed into extraction pipelines.
library;

/// Abstract base for all extractors.
abstract class BaseExtractor<T> {
  /// Human-readable name for logging / profiling.
  String get name;

  /// Extracts data of type [T] from [html].
  ///
  /// Returns null if the extractor cannot find relevant data.
  Future<T> extract(String html);
}
