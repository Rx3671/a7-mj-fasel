import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/core/utils/api_cache.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';

/// On-disk index of where things live on the mirror.
///
/// Resolving one episode costs five sequential requests:
///
/// ```
/// /?s=<title>            search          ~1.0 s
/// /seasons/<slug>        series overview ~0.9 s
/// /series/<slug>-الموسم-N season page     ~0.9 s
/// /episodes/<slug>       episode page     ~0.9 s
/// /video_player?token=…  player page      ~1.0 s
/// ```
///
/// The first three only discover *where* the content is, and that answer barely
/// changes. Caching them means every later episode of the same season skips
/// straight to the episode page: five hops become two, roughly 7.7 s → 2 s.
///
/// Entries expire after [ttl] so a rotated host or a rearranged catalogue is
/// re-discovered instead of guessed.
class MirrorIndexCache {
  MirrorIndexCache._();

  static final MirrorIndexCache instance = MirrorIndexCache._();

  static const String _kSearch = 'mirror_index_search';
  static const String _kEpisodes = 'mirror_index_episodes';

  /// Pages change rarely; six hours keeps the index useful across a session
  /// without holding a stale slug forever.
  static const Duration ttl = Duration(hours: 6);

  static const int maxEntries = 80;

  // ── search → content page ────────────────────────────────────────────────

  /// Cached content page URL for a search query. The query key includes the
  /// active mirror origin (`vN|origin|type|query`); only same-origin catalogue
  /// URLs are reusable, so a poisoned or stale foreign URL cannot be fetched.
  Future<String?> contentPage(String query) async {
    final expectedOrigin = _contentOriginFromKey(query);
    if (expectedOrigin == null) return null;
    final entry = await _get(_kSearch, _normalize(query));
    final url = entry?['url']?.toString() ?? '';
    return _isSameOriginCatalogueUrl(url, expectedOrigin) ? url : null;
  }

  Future<void> putContentPage(String query, String pageUrl) async {
    final expectedOrigin = _contentOriginFromKey(query);
    if (expectedOrigin == null ||
        !_isSameOriginCatalogueUrl(pageUrl, expectedOrigin)) {
      return;
    }
    await _put(_kSearch, _normalize(query), {'url': pageUrl});
  }

  // ── (series page, season) → episode list ─────────────────────────────────

  static String episodeKey(String seriesUrl, int season) =>
      '${_normalize(seriesUrl)}|$season';

  /// Cached episode links for a season, or null when absent or stale.
  Future<List<MirrorEpisodeLink>?> episodes(
    String seriesUrl,
    int season,
  ) async {
    final expectedOrigin = Uri.tryParse(seriesUrl);
    if (!_isHttpUri(expectedOrigin)) return null;
    final entry = await _get(_kEpisodes, episodeKey(seriesUrl, season));
    final raw = entry?['episodes'];
    if (raw is! List) return null;

    final out = <MirrorEpisodeLink>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final url = item['url']?.toString() ?? '';
      if (!_isSameOriginCatalogueUrl(url, expectedOrigin!)) continue;
      out.add(
        MirrorEpisodeLink(
          url: url,
          label: item['label']?.toString() ?? '',
          number: (item['n'] as num?)?.toInt(),
        ),
      );
    }
    return out.isEmpty ? null : out;
  }

  Future<void> putEpisodes(
    String seriesUrl,
    int season,
    List<MirrorEpisodeLink> episodes,
  ) async {
    final expectedOrigin = Uri.tryParse(seriesUrl);
    if (!_isHttpUri(expectedOrigin)) return;
    final catalogueEpisodes = episodes
        .where((e) => _isSameOriginCatalogueUrl(e.url, expectedOrigin!))
        .toList();
    if (catalogueEpisodes.isEmpty) return;
    await _put(_kEpisodes, episodeKey(seriesUrl, season), {
      'episodes': catalogueEpisodes
          .map((e) => {'url': e.url, 'label': e.label, 'n': e.number})
          .toList(),
    });
  }

  /// Drops both buckets. Best effort like the rest: without storage the index
  /// is empty on its own, so a failed clear costs nothing.
  Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kSearch);
      await prefs.remove(_kEpisodes);
    } catch (e) {
      debugPrint('[MirrorIndex] clear failed: $e');
    }
  }

  Future<int> size() async =>
      (await _read(_kSearch)).length + (await _read(_kEpisodes)).length;

  // ── internals ────────────────────────────────────────────────────────────

  static String _normalize(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  static Uri? _contentOriginFromKey(String key) {
    final parts = key.split('|');
    if (parts.length < 4 || !RegExp(r'^v\d+$').hasMatch(parts.first)) {
      return null;
    }
    final origin = Uri.tryParse(parts[1]);
    return _isHttpUri(origin) ? origin : null;
  }

  static bool _isHttpUri(Uri? uri) =>
      uri != null &&
      const {'http', 'https'}.contains(uri.scheme.toLowerCase()) &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;

  static bool _isSameOriginCatalogueUrl(String candidate, Uri expectedOrigin) {
    final uri = Uri.tryParse(candidate);
    return _isHttpUri(uri) &&
        uri!.origin == expectedOrigin.origin &&
        ApiCache.isCatalogueUrl(candidate);
  }

  Future<Map<String, dynamic>?> _get(String bucket, String key) async {
    final entries = await _read(bucket);
    final entry = entries[key];
    if (entry == null) return null;

    final at = DateTime.tryParse(entry['at']?.toString() ?? '');
    final age = at == null ? null : DateTime.now().difference(at);
    if (age == null || age.isNegative || age > ttl) {
      entries.remove(key);
      await _write(bucket, entries);
      return null;
    }
    return entry;
  }

  Future<void> _put(
    String bucket,
    String key,
    Map<String, dynamic> value,
  ) async {
    final entries = await _read(bucket);
    entries[key] = {...value, 'at': DateTime.now().toIso8601String()};

    if (entries.length > maxEntries) {
      final sorted = entries.entries.toList()
        ..sort(
          (a, b) => (b.value['at']?.toString() ?? '').compareTo(
            a.value['at']?.toString() ?? '',
          ),
        );
      entries
        ..clear()
        ..addEntries(sorted.take(maxEntries));
    }
    await _write(bucket, entries);
  }

  Future<Map<String, Map<String, dynamic>>> _read(String bucket) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(bucket);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return decoded.map(
        (k, v) => MapEntry(
          k.toString(),
          v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{},
        ),
      );
    } catch (e) {
      // Storage unavailable: resolve normally instead of failing.
      debugPrint('[MirrorIndex] read failed: $e');
      return {};
    }
  }

  Future<void> _write(
    String bucket,
    Map<String, Map<String, dynamic>> entries,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(bucket, jsonEncode(entries));
    } catch (e) {
      debugPrint('[MirrorIndex] write failed: $e');
    }
  }
}
