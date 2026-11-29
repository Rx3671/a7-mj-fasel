import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

/// Persistent store of resolved HLS quality URLs, keyed by what is playing.
///
/// Why this exists: resolving an episode costs five sequential mirror requests
/// (search → seasons → season page → episode page → player page), measured at
/// 7–12 s. The signed URLs stay valid for hours, so the same episode can be
/// played again with zero network calls.
///
/// Two rules keep it safe:
///  * an entry older than [ttl] is ignored, so a rotated host or expired
///    signature is never served;
///  * the key carries title + season + episode, so one episode can never answer
///    for another.
class PlaybackCache {
  PlaybackCache._();

  static final PlaybackCache instance = PlaybackCache._();

  static const String _kEntries = 'playback_quality_cache';

  /// Mirror signatures are minted per request and stay valid for hours; three
  /// hours keeps a comfortable margin while still guaranteeing freshness.
  static const Duration ttl = Duration(hours: 3);

  static const int maxEntries = 120;

  /// Stable identity of a playable item.
  static String keyFor({
    required String title,
    required bool isSeries,
    int? season,
    int? episode,
  }) {
    final normalized = title
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final s = isSeries ? (season ?? 1) : 0;
    final e = isSeries ? (episode ?? 1) : 0;
    return '${isSeries ? 's' : 'm'}|$normalized|$s|$e';
  }

  /// Cached quality URLs for [key], or null when absent or stale.
  Future<Map<String, String>?> get(String key) async {
    final entries = await _read();
    final entry = entries[key];
    if (entry == null) return null;

    final at = DateTime.tryParse(entry['at']?.toString() ?? '');
    if (at == null || DateTime.now().difference(at) > ttl) {
      entries.remove(key);
      await _write(entries);
      return null;
    }

    final links = entry['links'];
    if (links is! Map) return null;
    final out = <String, String>{};
    links.forEach((k, v) {
      final url = v?.toString() ?? '';
      if (url.isNotEmpty) out[k.toString()] = url;
    });
    return out.isEmpty ? null : out;
  }

  /// Stores [links] for [key].
  Future<void> put(String key, Map<String, String> links) async {
    if (links.isEmpty) return;
    final entries = await _read();

    entries[key] = {
      'links': links,
      'at': DateTime.now().toIso8601String(),
    };

    if (entries.length > maxEntries) {
      final sorted = entries.entries.toList()
        ..sort(
          (a, b) => (b.value['at']?.toString() ?? '')
              .compareTo(a.value['at']?.toString() ?? ''),
        );
      entries
        ..clear()
        ..addEntries(sorted.take(maxEntries));
    }
    await _write(entries);
  }

  /// Whether [key] has a live entry.
  Future<bool> has(String key) async => (await get(key)) != null;

  /// Drops one entry.
  Future<void> remove(String key) async {
    final entries = await _read();
    if (entries.remove(key) != null) await _write(entries);
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kEntries);
  }

  /// Number of live entries, for diagnostics.
  Future<int> size() async => (await _read()).length;

  Future<Map<String, Map<String, dynamic>>> _read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kEntries);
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
      // Storage unavailable (no binding, locked profile): behave as an empty
      // cache — playback must never fail because a cache is unreachable.
      debugPrint('[PlaybackCache] read failed: $e');
      return {};
    }
  }

  Future<void> _write(Map<String, Map<String, dynamic>> entries) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kEntries, jsonEncode(entries));
    } catch (e) {
      debugPrint('[PlaybackCache] write failed: $e');
    }
  }
}
