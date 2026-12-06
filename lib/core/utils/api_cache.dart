import 'dart:async';
import 'dart:collection';

import 'package:fasel_plus/core/models/domain_models.dart';

/// In-memory catalogue cache with bounded storage, TTL and request coalescing.
class ApiCache {
  ApiCache._();

  static final ApiCache instance = ApiCache._();
  static const int maxEntries = 120;
  static const catalogueTtl = Duration(minutes: 3);
  static const searchTtl = Duration(minutes: 2);

  final _entries = LinkedHashMap<String, _ApiCacheEntry>();
  final _pending = <String, Future<Object?>>{};

  T? get<T>(String key) {
    final entry = _entries.remove(key);
    if (entry == null || !DateTime.now().isBefore(entry.expiresAt)) return null;
    _entries[key] = entry;
    final value = entry.value;
    return value is T ? value as T : null;
  }

  Future<T> load<T>(
    String key,
    Duration ttl,
    Future<T> Function() fetch,
  ) async {
    final cached = get<T>(key);
    if (cached != null) return cached;
    final pending = _pending[key];
    if (pending != null) return await pending as T;

    final operation = Future<T>.sync(fetch);
    _pending[key] = operation;
    try {
      final value = await operation;
      if (identical(_pending[key], operation)) put(key, value, ttl);
      return value;
    } finally {
      if (identical(_pending[key], operation)) _pending.remove(key);
    }
  }

  void put(String key, Object? value, Duration ttl) {
    if (!isCatalogueUrl(key) || !_cacheable(value) || ttl <= Duration.zero) {
      return;
    }
    _entries.remove(key);
    _entries[key] = _ApiCacheEntry(value!, DateTime.now().add(ttl));
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  void invalidatePrefix(String prefix) {
    _entries.removeWhere((key, _) => key.startsWith(prefix));
    _pending.removeWhere((key, _) => key.startsWith(prefix));
  }

  static final _encodedByte = RegExp(r'%([0-9a-f]{2})');

  /// Catalogue page and image links may be retained. HLS playlists may not.
  static bool isCatalogueUrl(String? url) {
    if (url == null || url.isEmpty) return true;
    final value = url.toLowerCase();
    if (value.contains('.m3u8')) return false;
    if (!value.contains('%')) return true;
    final decoded = value.replaceAllMapped(_encodedByte, (match) {
      return String.fromCharCode(int.parse(match.group(1)!, radix: 16));
    });
    return !decoded.toLowerCase().contains('.m3u8');
  }

  static bool _cacheable(Object? value) => switch (value) {
    Movie movie =>
      isCatalogueUrl(movie.contentUrl) &&
          isCatalogueUrl(movie.imageUrl) &&
          isCatalogueUrl(movie.dataPlayback),
    FeaturedContent card =>
      isCatalogueUrl(card.contentUrl) &&
          isCatalogueUrl(card.watchUrl) &&
          isCatalogueUrl(card.backdropUrl),
    Episode episode =>
      isCatalogueUrl(episode.watchUrl) && isCatalogueUrl(episode.imageUrl),
    SliderSection section => section.initialMovies.every(_cacheable),
    ContentDetails details =>
      details.title != 'Unknown Title' &&
          isCatalogueUrl(details.watchUrl) &&
          isCatalogueUrl(details.trailerId) &&
          isCatalogueUrl(details.imageUrl) &&
          isCatalogueUrl(details.backdropUrl) &&
          details.episodes.every(_cacheable) &&
          details.related.every(_cacheable) &&
          details.cast.every(
            (member) =>
                isCatalogueUrl(member.imageUrl) &&
                isCatalogueUrl(member.profileUrl),
          ),
    List<Object?> items => items.isNotEmpty && items.every(_cacheable),
    _ => false,
  };
}

class _ApiCacheEntry {
  const _ApiCacheEntry(this.value, this.expiresAt);

  final Object value;
  final DateTime expiresAt;
}
