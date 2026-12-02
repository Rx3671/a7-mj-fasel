/// Per-media-load guards for bounded playback recovery.
///
/// A signed stream can fail for more than one quality, but recovery must not
/// revisit the same URL or repeatedly renew the same authorization. The page
/// owns this state and starts a new generation only when loading a new item (or
/// the user explicitly retries that item).
class PlaybackRecovery {
  int _generation = 0;
  bool _renewalStarted = false;
  bool _renewalInProgress = false;
  int _bufferingStallExtensions = 0;
  int _automaticRetries = 0;
  Duration _lastPlaybackPosition = Duration.zero;
  final Set<String> _attemptedUrls = <String>{};

  /// Allows one bounded buffering grace window after the initial stall window.
  static const int maxBufferingStallExtensions = 1;
  static const int maxAutomaticRetries = 2;

  static const Duration playerInitializationTimeout = Duration(seconds: 30);
  static const Duration streamRenewalTimeout = Duration(seconds: 20);

  /// Bounds an asynchronous playback boundary without assuming the underlying
  /// platform Future supports cancellation.
  Future<T> withTimeout<T>(Future<T> operation, Duration timeout) =>
      operation.timeout(timeout);

  int startLoad() {
    _generation++;
    _renewalStarted = false;
    _renewalInProgress = false;
    _bufferingStallExtensions = 0;
    _lastPlaybackPosition = Duration.zero;
    _attemptedUrls.clear();
    return _generation;
  }

  int get generation => _generation;

  bool isCurrent(int generation) => generation == _generation;

  bool get isRenewalInProgress => _renewalInProgress;

  int get automaticRetriesUsed => _automaticRetries;

  bool tryScheduleAutomaticRetry() {
    if (_automaticRetries >= maxAutomaticRetries) return false;
    _automaticRetries++;
    return true;
  }

  void resetAutomaticRetries() => _automaticRetries = 0;

  void observePlaybackPosition({
    required Duration position,
    required bool isPlaying,
    required int generation,
  }) {
    if (!isCurrent(generation)) return;
    if (isPlaying && position > _lastPlaybackPosition) {
      resetAutomaticRetries();
    }
    _lastPlaybackPosition = position;
  }

  /// Claims the single renewal attempt for this load.
  bool tryBeginRenewal(int generation) {
    if (!isCurrent(generation) || _renewalStarted) return false;
    _renewalStarted = true;
    _renewalInProgress = true;
    return true;
  }

  void finishRenewal(int generation) {
    if (isCurrent(generation)) _renewalInProgress = false;
  }

  /// Records an opened URL. URL identity, not the display quality label, is
  /// used because mirrors can expose aliases for the same playlist.
  void recordAttempt(String url, int generation) {
    if (!isCurrent(generation) || url.trim().isEmpty) return;
    _attemptedUrls.add(url.trim());
    // A new candidate gets its own bounded stall budget.
    _bufferingStallExtensions = 0;
  }

  bool wasAttempted(String url, int generation) =>
      isCurrent(generation) && _attemptedUrls.contains(url.trim());

  /// Returns the first untried non-empty quality URL in the supplied order.
  ///
  /// The mirror extractor orders qualities by preference; retaining that order
  /// makes fallback deterministic while ensuring labels that alias one URL do
  /// not create a retry loop.
  MapEntry<String, String>? nextUntriedQuality(
    Map<String, String> qualities,
    int generation,
  ) {
    if (!isCurrent(generation)) return null;
    for (final entry in qualities.entries) {
      final url = entry.value.trim();
      if (url.isNotEmpty && !_attemptedUrls.contains(url)) return entry;
    }
    return null;
  }

  /// Grants one additional watchdog interval for a stream still buffering at
  /// zero position. A second timeout is terminal instead of rearming forever.
  bool shouldExtendBufferingStall({
    required Duration position,
    required bool isBuffering,
    required int generation,
  }) {
    if (!isCurrent(generation)) return false;
    if (position > Duration.zero) {
      _bufferingStallExtensions = 0;
      return false;
    }
    if (!isBuffering ||
        _bufferingStallExtensions >= maxBufferingStallExtensions) {
      return false;
    }
    _bufferingStallExtensions++;
    return true;
  }
}
