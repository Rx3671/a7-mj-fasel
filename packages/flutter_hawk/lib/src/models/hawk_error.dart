/// Structured error types for flutter_hawk.
///
/// Uses a sealed class hierarchy to enable exhaustive pattern matching
/// on error types. Every error carries a human-readable [message] and
/// an optional [cause] for chaining.
library;

/// Base sealed class for all hawk errors.
sealed class HawkError implements Exception {
  /// Human-readable description of what went wrong.
  final String message;

  /// Optional underlying cause (e.g., DioException, FormatException).
  final Object? cause;

  /// Optional stack trace captured at error creation.
  final StackTrace? stackTrace;

  const HawkError(this.message, {this.cause, this.stackTrace});

  @override
  String toString() => 'HawkError($runtimeType): $message';
}

/// Network-level failure: connection refused, DNS failure, HTTP error codes.
class NetworkError extends HawkError {
  final int? statusCode;
  final String? url;

  const NetworkError(
    super.message, {
    this.statusCode,
    this.url,
    super.cause,
    super.stackTrace,
  });
}

/// Timeout during fetch or extraction.
class TimeoutError extends HawkError {
  final Duration timeout;
  final String? url;

  const TimeoutError(
    super.message, {
    required this.timeout,
    this.url,
    super.cause,
    super.stackTrace,
  });
}

/// HTML document could not be parsed (malformed, truncated, empty).
class ParseError extends HawkError {
  final int? byteLength;

  const ParseError(
    super.message, {
    this.byteLength,
    super.cause,
    super.stackTrace,
  });
}

/// CSS selector or DOM query matched nothing.
class SelectorNotFoundError extends HawkError {
  final String selector;

  const SelectorNotFoundError(
    super.message, {
    required this.selector,
    super.cause,
    super.stackTrace,
  });
}

/// Inline `<script>` content could not be analysed.
class ScriptParseError extends HawkError {
  final String? scriptSnippet;

  const ScriptParseError(
    super.message, {
    this.scriptSnippet,
    super.cause,
    super.stackTrace,
  });
}

/// JWPlayer configuration was expected but not found on the page.
class JWPlayerNotFoundError extends HawkError {
  const JWPlayerNotFoundError(
    super.message, {
    super.cause,
    super.stackTrace,
  });
}

/// An unsupported or unrecognised JS pattern was encountered.
class UnsupportedPatternError extends HawkError {
  final String? pattern;

  const UnsupportedPatternError(
    super.message, {
    this.pattern,
    super.cause,
    super.stackTrace,
  });
}

/// Some data was extracted successfully, but the extraction is incomplete.
/// Carries the [partialResult] that was recovered.
class PartialExtractionError extends HawkError {
  final Object partialResult;

  const PartialExtractionError(
    super.message, {
    required this.partialResult,
    super.cause,
    super.stackTrace,
  });
}
