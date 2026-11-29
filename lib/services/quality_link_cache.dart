/// In-memory store of resolved quality URLs for the item that is playing.
///
/// The mirror hands over every quality of an episode or film in one pass. Re-
/// resolving on every switch cost ~9–12 s, so the URLs are kept while the same
/// item is open and dropped the moment the item changes.
///
/// Keyed by the identity of what is playing (title + season + episode), never
/// by the stream URL, because that URL changes on each sign.
class QualityLinkCache {
  QualityLinkCache._();

  static final QualityLinkCache instance = QualityLinkCache._();

  String? _key;
  Map<String, String> _links = const {};

  /// Caches [links] as the quality set of [key], replacing any other item.
  void store(String key, Map<String, String> links) {
    if (links.isEmpty) return;
    if (key != _key) {
      _key = key;
      _links = Map<String, String>.unmodifiable(links);
      return;
    }
    // Same item: merge so a partial resolve does not drop known qualities.
    _links = Map<String, String>.unmodifiable({..._links, ...links});
  }

  /// Links for [key], or null when the cached set belongs to another item.
  Map<String, String>? forKey(String key) =>
      key == _key && _links.isNotEmpty ? _links : null;

  /// URL of [label] for [key], or null when unknown.
  String? urlFor(String key, String label) => forKey(key)?[label];

  /// Whether any quality of [key] is cached.
  bool has(String key) => forKey(key) != null;

  /// Drops everything except [keepKey]; pass null to clear.
  void retain(String? keepKey) {
    if (keepKey == _key) return;
    _key = keepKey;
    _links = const {};
  }

  void clear() => retain(null);
}
