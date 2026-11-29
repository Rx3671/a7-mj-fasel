/// Configurable retry policy with exponential backoff.
///
/// Determines whether a failed request should be retried based on the
/// error type, HTTP status code, and attempt count. Backoff durations
/// increase exponentially to avoid thundering herd problems.
library;

class RetryPolicy {
  /// Maximum number of retry attempts (0 = no retries).
  final int maxRetries;

  /// Base backoff duration. Multiplied by attempt number.
  final Duration baseBackoff;

  /// Maximum backoff cap to prevent excessive waits.
  final Duration maxBackoff;

  /// HTTP status codes that should trigger a retry.
  final Set<int> retryableStatusCodes;

  const RetryPolicy({
    this.maxRetries = 2,
    this.baseBackoff = const Duration(milliseconds: 500),
    this.maxBackoff = const Duration(seconds: 10),
    this.retryableStatusCodes = const {502, 503, 504, 429},
  });

  /// No retries at all.
  static const none = RetryPolicy(maxRetries: 0);

  /// Aggressive retry (3 attempts, short backoff).
  static const aggressive = RetryPolicy(
    maxRetries: 3,
    baseBackoff: Duration(milliseconds: 300),
  );

  /// Computes the backoff duration for a given [attempt] (0-indexed).
  Duration backoffFor(int attempt) {
    final ms = baseBackoff.inMilliseconds * (attempt + 1);
    final capped = ms.clamp(0, maxBackoff.inMilliseconds);
    return Duration(milliseconds: capped);
  }

  /// Whether the given [statusCode] is retryable.
  bool isRetryableStatus(int? statusCode) {
    if (statusCode == null) return false;
    return retryableStatusCodes.contains(statusCode);
  }

  /// Whether another retry should be attempted.
  bool shouldRetry(int attempt) => attempt < maxRetries;
}
