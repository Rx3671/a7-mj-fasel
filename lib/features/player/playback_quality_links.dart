import 'package:fasel_plus/core/models/watch_data.dart';

/// Playback-only stream links for one item/load; never stored outside this
/// instance. Capture [generation] before asynchronous discovery or renewal and
/// pass it to [update] so a result from an earlier item cannot replace links.
class PlaybackQualityLinks {
  static const String autoLabel = 'تلقائي';
  // Signed links are described by the provider as valid for at most six hours.
  // Allow time to remint before that limit instead of reopening a dead URL.
  static const Duration maxAge = Duration(hours: 5);

  int _generation = 0;
  Map<String, String> _options = const <String, String>{};
  String? _referer;
  DateTime? _resolvedAt;

  int get generation => _generation;

  /// A read-only snapshot of the current links (including the auto option).
  Map<String, String> get options => _options;

  String? get autoUrl => _options[autoLabel];
  String? get referer => _referer;
  bool get hasOptions => _options.isNotEmpty;
  bool get hasSpecificQualities => _options.keys.any((key) => key != autoLabel);
  bool isStale(DateTime now) =>
      _resolvedAt == null ||
      now.difference(_resolvedAt!) >= maxAge ||
      now.isBefore(_resolvedAt!);

  String? urlFor(String label) {
    final normalized = _isAutoLabel(label) ? autoLabel : label.trim();
    return _options[normalized];
  }

  /// Clears the previous item immediately and invalidates pending completions.
  int reset() {
    _generation++;
    _options = const <String, String>{};
    _referer = null;
    _resolvedAt = null;
    return _generation;
  }

  /// Replaces links atomically only when this result has a usable stream URL.
  /// Metadata-only responses leave both the links and their referer untouched.
  /// Returns true if fresh links were accepted; false for stale/empty results.
  bool update(
    WatchPageData data, {
    required int generation,
    DateTime? resolvedAt,
  }) {
    if (generation != _generation) return false;

    final discovered = <String, String>{};
    for (final entry
        in data.qualities?.entries ?? const <MapEntry<String, String>>[]) {
      final label = entry.key.trim();
      final url = entry.value.trim();
      if (label.isEmpty || label.startsWith('_') || url.isEmpty) continue;
      final normalized = _isAutoLabel(label) ? autoLabel : label;
      discovered[normalized] = url;
    }

    final streamUrl = data.streamUrl?.trim();
    if (streamUrl != null && streamUrl.isNotEmpty) {
      // The explicit master takes precedence over aliases in the quality map.
      discovered[autoLabel] = streamUrl;
    }
    if (discovered.isEmpty) return false;

    final autoUrl = discovered.remove(autoLabel) ?? discovered.values.first;
    _options = Map<String, String>.unmodifiable(<String, String>{
      autoLabel: autoUrl,
      ...discovered,
    });
    final referer = data.streamReferer?.trim();
    _referer = referer == null || referer.isEmpty ? null : referer;
    _resolvedAt = resolvedAt ?? DateTime.now();
    return true;
  }

  static bool _isAutoLabel(String label) {
    final normalized = label.trim();
    return normalized.toLowerCase() == 'auto' || normalized == autoLabel;
  }
}
