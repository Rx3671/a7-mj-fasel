import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/cloud_account.dart';

import 'package:fasel_plus/core/models/domain_models.dart';

/// Local watchlist (favourites), independent of the transport account.
///
/// Entries are keyed by the content URL, so saving twice never duplicates.
/// The poster is stored as a local path when it has been cached, with the
/// source URL kept beside it for a re-fetch.
class WatchlistStore {
  const WatchlistStore._();

  static const String _kList = 'local_watchlist';
  static Future<void> _pendingWrite = Future<void>.value();

  static Future<T> _mutate<T>(Future<T> Function() update) {
    final next = _pendingWrite.then((_) => update());
    _pendingWrite = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  /// Waits until writes for the current account have reached preferences.
  static Future<void> flushPendingWrites() => _pendingWrite;

  /// Adds or replaces an entry.
  static Future<void> add({
    required String contentUrl,
    required String title,
    String? imageUrl,
    String? posterPath,
    String? type,
    String? section,
  }) => _mutate(() async {
    if (contentUrl.trim().isEmpty) return;
    final items = await _read();

    items[contentUrl] = {
      'url': contentUrl,
      'title': title,
      'image': imageUrl,
      'poster': posterPath,
      'type': type,
      'section': section,
      'at': DateTime.now().toIso8601String(),
    };
    await _write(items);
  });

  static Future<void> remove(String contentUrl) => _mutate(() async {
    final items = await _read();
    if (items.remove(contentUrl) != null) await _write(items);
  });

  /// Toggles and returns the new state (`true` = now saved).
  static Future<bool> toggle({
    required String contentUrl,
    required String title,
    String? imageUrl,
    String? posterPath,
    String? type,
    String? section,
  }) => _mutate(() async {
    final items = await _read();
    if (items.remove(contentUrl) != null) {
      await _write(items);
      return false;
    }
    if (contentUrl.trim().isEmpty) return false;
    items[contentUrl] = {
      'url': contentUrl,
      'title': title,
      'image': imageUrl,
      'poster': posterPath,
      'type': type,
      'section': section,
      'at': DateTime.now().toIso8601String(),
    };
    await _write(items);
    return true;
  });

  static Future<bool> contains(String contentUrl) async {
    return (await _read()).containsKey(contentUrl);
  }

  /// All saved content URLs.
  static Future<Set<String>> ids() async => (await _read()).keys.toSet();

  /// Every entry, newest first, as displayable movies.
  ///
  /// The local poster path wins over the remote URL so a cached image is used
  /// without another request.
  static Future<List<Movie>> all() async {
    final items = await _read();
    final list = items.values.toList()
      ..sort(
        (a, b) =>
            (b['at']?.toString() ?? '').compareTo(a['at']?.toString() ?? ''),
      );

    return list.map((raw) {
      final poster = raw['poster']?.toString();
      final image = raw['image']?.toString() ?? '';
      return Movie(
        title: raw['title']?.toString() ?? '',
        imageUrl: (poster != null && poster.isNotEmpty) ? poster : image,
        contentUrl: raw['url']?.toString() ?? '',
        dataType: raw['type']?.toString(),
        dataSection: raw['section']?.toString(),
      );
    }).toList();
  }

  /// Stores the cached poster path for an existing entry.
  static Future<void> setPoster(String contentUrl, String path) =>
      _mutate(() async {
        final items = await _read();
        final entry = items[contentUrl];
        if (entry == null) return;
        entry['poster'] = path;
        await _write(items);
      });

  static Future<void> clear() => _mutate(() async {
    final key = AccountDataScope.key(_kList);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(key);
  });

  /// Raw items for the cloud snapshot.
  static Future<List<Map<String, dynamic>>> rawItems() async {
    final items = await _read();
    return items.values.toList();
  }

  /// Restores an entry map straight into the store (cloud hydration).
  ///
  /// Newest wins on the entry's own `at` timestamp, so pulling the cloud can
  /// never roll back an entry this device saved after the snapshot was taken.
  /// The cached poster path stays when the incoming copy has none.
  static Future<void> restore(Map<String, dynamic> json) => _mutate(() async {
    final url = json['url']?.toString();
    if (url == null || url.isEmpty) return;
    final items = await _read();
    final existing = items[url];
    if (existing != null) {
      final incomingAt = DateTime.tryParse(json['at']?.toString() ?? '');
      final currentAt = DateTime.tryParse(existing['at']?.toString() ?? '');
      if (incomingAt != null &&
          currentAt != null &&
          !incomingAt.isAfter(currentAt)) {
        return;
      }
      final incoming = Map<String, dynamic>.from(json);
      final poster = incoming['poster']?.toString() ?? '';
      if (poster.isEmpty) {
        final cached = existing['poster']?.toString() ?? '';
        if (cached.isNotEmpty) incoming['poster'] = cached;
      }
      items[url] = incoming;
    } else {
      items[url] = Map<String, dynamic>.from(json);
    }
    // Hydration: restoring from the cloud must not write the same data back.
    await _write(items, syncCloud: false);
  });

  static Future<Map<String, Map<String, dynamic>>> _read() async {
    final key = AccountDataScope.key(_kList);
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return decoded.map(
        (k, v) => MapEntry(
          k.toString(),
          v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{},
        ),
      );
    } catch (e) {
      debugPrint('[Watchlist] read failed: $e');
      return {};
    }
  }

  static Future<void> _write(
    Map<String, Map<String, dynamic>> items, {
    bool syncCloud = true,
  }) async {
    final key = AccountDataScope.key(_kList);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(items));
    if (syncCloud) CloudAccount.instance.scheduleDataSync();
  }
}
