import 'dart:collection';

/// A simple Least-Recently-Used (LRU) bounded cache.
/// When the cache reaches [maxSize], the oldest (least recently accessed)
/// item is evicted to make room for new entries.
class BoundedCache<K, V> {
  final int maxSize;
  final LinkedHashMap<K, V> _map = LinkedHashMap<K, V>();

  BoundedCache({required this.maxSize});

  /// Retrieves the value for [key] and marks it as recently used.
  V? get(K key) {
    if (_map.containsKey(key)) {
      // Move to end to indicate it is the most recently used
      final value = _map.remove(key) as V;
      _map[key] = value;
      return value;
    }
    return null;
  }

  /// Retrieves the value without marking it as recently used (no side effects).
  V? peek(K key) => _map[key];

  /// Index operator for convenient retrieval.
  V? operator [](K key) => get(key);

  /// Inserts or updates the value for [key]. If adding exceeds [maxSize],
  /// the oldest entry is removed.
  void put(K key, V value) {
    _map.remove(key);
    _map[key] = value;
    if (_map.length > maxSize) {
      // Remove the first item (oldest/least recently used)
      _map.remove(_map.keys.first);
    }
  }

  /// Index assignment operator for convenient insertion.
  void operator []=(K key, V value) => put(key, value);

  bool containsKey(K key) => _map.containsKey(key);

  void remove(K key) => _map.remove(key);

  void clear() => _map.clear();

  int get length => _map.length;
}
