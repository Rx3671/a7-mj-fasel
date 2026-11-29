/// TTL-aware LRU (Least-Recently-Used) cache.
///
/// Provides O(1) lookup and O(1) insertion with automatic eviction
/// of expired and least-recently-used entries. Thread-safe for
/// single-isolate Dart execution.
library;

import 'dart:collection';

/// A cache entry with value and creation timestamp.
class _CacheEntry<V> {
  final V value;
  final DateTime createdAt;

  _CacheEntry(this.value) : createdAt = DateTime.now();

  bool isExpired(Duration ttl) =>
      DateTime.now().difference(createdAt) >= ttl;
}

/// A bounded, TTL-aware LRU cache.
///
/// - [maxSize]: Maximum number of entries. When exceeded, the oldest
///   (least recently accessed) entry is evicted.
/// - [ttl]: Time-to-live for each entry. Expired entries are lazily
///   evicted on access.
class CacheManager<K, V> {
  final int maxSize;
  final Duration ttl;
  final LinkedHashMap<K, _CacheEntry<V>> _map =
      LinkedHashMap<K, _CacheEntry<V>>();

  /// Tracks cache statistics.
  int _hits = 0;
  int _misses = 0;
  int _evictions = 0;

  CacheManager({
    this.maxSize = 100,
    this.ttl = const Duration(minutes: 10),
  });

  /// Retrieves the value for [key], marking it as recently used.
  /// Returns null if not found or expired.
  V? get(K key) {
    final entry = _map[key];
    if (entry == null) {
      _misses++;
      return null;
    }
    if (entry.isExpired(ttl)) {
      _map.remove(key);
      _evictions++;
      _misses++;
      return null;
    }
    // Move to end (most recently used)
    _map.remove(key);
    _map[key] = entry;
    _hits++;
    return entry.value;
  }

  /// Peeks at the value without affecting LRU ordering or checking TTL.
  V? peek(K key) => _map[key]?.value;

  /// Inserts or updates the value for [key].
  void put(K key, V value) {
    _map.remove(key);
    _map[key] = _CacheEntry(value);
    _enforceMaxSize();
  }

  /// Whether [key] exists and is not expired.
  bool containsKey(K key) {
    final entry = _map[key];
    if (entry == null) return false;
    if (entry.isExpired(ttl)) {
      _map.remove(key);
      _evictions++;
      return false;
    }
    return true;
  }

  /// Removes [key] from the cache.
  V? remove(K key) {
    final entry = _map.remove(key);
    return entry?.value;
  }

  /// Clears all entries.
  void clear() {
    _map.clear();
  }

  /// Removes all expired entries proactively.
  int purgeExpired() {
    final before = _map.length;
    _map.removeWhere((_, entry) => entry.isExpired(ttl));
    final purged = before - _map.length;
    _evictions += purged;
    return purged;
  }

  /// Current number of entries (including possibly expired ones).
  int get length => _map.length;

  /// Cache hit count since creation.
  int get hits => _hits;

  /// Cache miss count since creation.
  int get misses => _misses;

  /// Eviction count since creation.
  int get evictions => _evictions;

  /// Hit rate as a fraction [0.0, 1.0].
  double get hitRate {
    final total = _hits + _misses;
    return total == 0 ? 0.0 : _hits / total;
  }

  /// Enforces the maximum size by evicting the oldest entries.
  void _enforceMaxSize() {
    while (_map.length > maxSize) {
      _map.remove(_map.keys.first);
      _evictions++;
    }
  }

  @override
  String toString() =>
      'CacheManager(size: ${_map.length}/$maxSize, '
      'hits: $_hits, misses: $_misses, '
      'hitRate: ${(hitRate * 100).toStringAsFixed(1)}%)';
}
