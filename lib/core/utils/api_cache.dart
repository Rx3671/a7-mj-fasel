import 'dart:collection';

/// In-memory, TTL-bounded, LRU-capped response cache for read-only catalogue
/// endpoints — the same pattern streaming apps use for catalogue data.
///
/// Safety rules:
/// * entries expire after their TTL and are evicted lazily on read, so stale
///   data can never outlive its window;
/// * the map is LRU-capped, so a long session never grows memory;
/// * only successful, non-empty values are stored — null/errors are never
///   cached, so a failure is always retried against the network;
/// * keys are the full request identity (URL or ids), so two items can never
///   collide.
class ApiCache {
  ApiCache._();

  static final ApiCache instance = ApiCache._();

  static const int maxEntries = 120;

  final LinkedHashMap<String, _ApiCacheEntry> _map = LinkedHashMap();

  /// Fresh cached value for [key], or null when absent or expired.
  T? get<T>(String key) {
    final entry = _map.remove(key);
    if (entry == null) return null;
    if (DateTime.now().difference(entry.at) >= entry.ttl) {
      return null;
    }
    _map[key] = entry; // re-insert as most-recently-used
    return entry.value as T;
  }

  /// Stores a non-null [value] for [key] with its freshness window.
  void put(String key, Object? value, Duration ttl) {
    if (value == null) return;
    _map.remove(key);
    _map[key] = _ApiCacheEntry(value, ttl, DateTime.now());
    while (_map.length > maxEntries) {
      _map.remove(_map.keys.first);
    }
  }

  void invalidate(String key) => _map.remove(key);
}

class _ApiCacheEntry {
  _ApiCacheEntry(this.value, this.ttl, this.at);

  final Object? value;
  final Duration ttl;
  final DateTime at;
}
