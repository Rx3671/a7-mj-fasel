import 'dart:convert';

import 'package:crypto/crypto.dart' as sha;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

/// Namespaces local user data by the local account's normalized e-mail.
///
/// The account owner is intentionally kept separate from the FaselPlus
/// transport session: the latter is shared for content access and must never
/// determine which viewer's local lists are loaded.
class AccountDataScope {
  AccountDataScope._();

  static const String ownerPreferenceKey = 'local_data_owner';
  static const String _anonymousScope = 'unassigned';

  /// Data written by previous versions before account namespaces existed.
  static const List<String> _legacyDataKeys = [
    'local_watchlist',
    'resume_entries',
    'finished_entries',
    'resume_enabled',
    'playback_sync_pending_v1',
    'playback_queue_seeded_v1',
    'fasel_watch_progress_v1',
    'cloud_last_successful_sync_v1',
    'fasel_downloads_v1',
    'episode_reminders_v1',
  ];

  static String? _owner;
  static bool _initialized = false;
  static Future<void>? _initializing;

  /// The normalized owner currently selected for local data operations.
  static String? get owner => _owner;

  /// Loads the persisted owner before any account-scoped store is used.
  static Future<void> initialize() {
    if (_initialized) return Future<void>.value();
    return _initializing ??= _initialize().whenComplete(
      () => _initializing = null,
    );
  }

  static Future<void> _initialize() async {
    final prefs = await SharedPreferences.getInstance();
    final recordedOwner = _normalize(prefs.getString(ownerPreferenceKey));
    final account = _decodeMap(prefs.getString('local_account'));
    final cachedOwner = _normalize(account?['email']?.toString());
    // Preserve the legacy lists for their recorded owner BEFORE reconciling a
    // partially completed account switch. The cached login determines which
    // namespace may be shown on restart, never the stale scope marker.
    final legacyOwner = recordedOwner ?? cachedOwner;
    if (legacyOwner != null) await _migrateLegacyData(prefs, legacyOwner);
    _owner = cachedOwner ?? recordedOwner;
    if (_owner != null) await prefs.setString(ownerPreferenceKey, _owner!);
    _initialized = true;
  }

  /// Returns a preference key isolated to the selected local account.
  ///
  /// Call [initialize] during app startup before accessing account-owned stores.
  static String key(String baseKey) {
    final owner = _owner;
    final suffix = owner == null
        ? _anonymousScope
        : sha.sha256.convert(utf8.encode(owner)).toString();
    return '${baseKey}_account_$suffix';
  }

  /// Selects an account without copying another account's namespaced data.
  ///
  /// Legacy unscoped data is migrated by [initialize] only when its recorded
  /// owner or cached login identifies that owner. Unowned legacy data is kept
  /// untouched, never shown or uploaded as a new account's history.
  static Future<bool> activate(String? email) async {
    await initialize();
    final next = _normalize(email);
    if (_owner == next) return false;

    final prefs = await SharedPreferences.getInstance();
    if (next == null) {
      await prefs.remove(ownerPreferenceKey);
    } else {
      await prefs.setString(ownerPreferenceKey, next);
    }
    _owner = next;
    _initialized = true;
    return true;
  }

  /// Moves data when the same account changes its email address.
  static Future<void> moveOwner(String oldEmail, String newEmail) async {
    await initialize();
    final oldOwner = _normalize(oldEmail);
    final newOwner = _normalize(newEmail);
    if (oldOwner == null || newOwner == null || oldOwner == newOwner) return;

    final prefs = await SharedPreferences.getInstance();
    for (final baseKey in _legacyDataKeys) {
      final oldKey = _keyForOwner(baseKey, oldOwner);
      final newKey = _keyForOwner(baseKey, newOwner);
      final oldValue = prefs.get(oldKey);
      if (oldValue == null) continue;
      final newValue = prefs.get(newKey);
      final merged = _merge(baseKey, oldValue, newValue);
      await _writeValue(prefs, newKey, merged);
      await prefs.remove(oldKey);
    }

    if (_owner == oldOwner) {
      await prefs.setString(ownerPreferenceKey, newOwner);
      _owner = newOwner;
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _owner = null;
    _initialized = false;
    _initializing = null;
  }

  static Future<void> _migrateLegacyData(
    SharedPreferences prefs,
    String owner,
  ) async {
    for (final baseKey in _legacyDataKeys) {
      final legacy = prefs.get(baseKey);
      if (legacy == null) continue;
      final scoped = _keyForOwner(baseKey, owner);
      final existing = prefs.get(scoped);
      await _writeValue(prefs, scoped, _merge(baseKey, legacy, existing));
      await prefs.remove(baseKey);
    }
  }

  static String _keyForOwner(String baseKey, String owner) {
    final suffix = sha.sha256.convert(utf8.encode(owner)).toString();
    return '${baseKey}_account_$suffix';
  }

  static String? _normalize(String? email) {
    final normalized = email?.trim().toLowerCase();
    return normalized == null || normalized.isEmpty ? null : normalized;
  }

  static Object? _merge(String baseKey, Object? source, Object? destination) {
    if (destination == null) return source;
    if (source == null) return destination;
    if (baseKey == 'resume_enabled' || baseKey == 'playback_queue_seeded_v1') {
      return destination;
    }

    final sourceMap = _decodeMap(source);
    final destinationMap = _decodeMap(destination);
    if (sourceMap == null || destinationMap == null) return destination;

    if (baseKey == 'playback_sync_pending_v1') {
      final sourceItems = _decodeMap(sourceMap['items']) ?? <String, dynamic>{};
      final destinationItems =
          _decodeMap(destinationMap['items']) ?? <String, dynamic>{};
      return jsonEncode({
        'v': destinationMap['v'] ?? sourceMap['v'],
        'seq': _maxNumber(sourceMap['seq'], destinationMap['seq']),
        'items': {...sourceItems, ...destinationItems},
      });
    }

    final merged = <String, dynamic>{...sourceMap};
    for (final entry in destinationMap.entries) {
      final previous = merged[entry.key];
      merged[entry.key] = _newerRecord(previous, entry.value);
    }
    return jsonEncode(merged);
  }

  static Map<String, dynamic>? _decodeMap(Object? value) {
    try {
      final decoded = value is String ? jsonDecode(value) : value;
      if (decoded is! Map) return null;
      return Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }
  }

  static Object? _newerRecord(Object? first, Object? second) {
    if (first is! Map || second is! Map) return second;
    final firstAt = DateTime.tryParse(
      first['at']?.toString() ?? first['updatedAt']?.toString() ?? '',
    );
    final secondAt = DateTime.tryParse(
      second['at']?.toString() ?? second['updatedAt']?.toString() ?? '',
    );
    if (firstAt != null && secondAt != null && firstAt.isAfter(secondAt)) {
      return first;
    }
    return second;
  }

  static int _maxNumber(Object? first, Object? second) {
    final a = (first as num?)?.toInt() ?? 0;
    final b = (second as num?)?.toInt() ?? 0;
    return a > b ? a : b;
  }

  static Future<void> _writeValue(
    SharedPreferences prefs,
    String key,
    Object? value,
  ) async {
    if (value is String) {
      await prefs.setString(key, value);
    } else if (value is bool) {
      await prefs.setBool(key, value);
    } else if (value is int) {
      await prefs.setInt(key, value);
    } else if (value is double) {
      await prefs.setDouble(key, value);
    } else if (value is List<String>) {
      await prefs.setStringList(key, value);
    } else if (value != null) {
      await prefs.setString(key, jsonEncode(value));
    }
  }
}
