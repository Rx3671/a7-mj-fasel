import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'package:fasel_plus/services/account_data_scope.dart';

/// Quota rules for pulling the account document from `users/{uid}`.
///
/// Every pull is one Firestore read. The home page hydrates on startup, on
/// every return from the background, and from pull-to-refresh; without a gap
/// an idle viewer burns reads every few minutes for data that rarely changes.
/// Pages that land inside [minPullGap] of a completed sync reuse the local
/// stores instead, and a manual refresh always forces a real pull.
class DataRefreshPolicy {
  const DataRefreshPolicy._();

  /// Minimum distance between automatic cloud pulls of the account document.
  static const Duration minPullGap = Duration(minutes: 15);

  /// True when the local copy may stand in for a cloud pull.
  ///
  /// A null [lastSync] means nothing was recorded yet, so the pull happens.
  /// Forced refreshes (manual sync, pull-to-refresh, sign-in) never skip.
  static bool shouldSkipPull({
    required DateTime? lastSync,
    required DateTime now,
    required bool forced,
  }) {
    if (forced || lastSync == null) return false;
    return now.difference(lastSync) < minPullGap;
  }
}

/// Persists when the account data was last synced with the cloud.
abstract class LastSyncStamp {
  /// When the last successful sync completed, or null when never recorded.
  Future<DateTime?> lastSyncAt();

  /// Records a completed sync (a successful pull or a successful write).
  Future<void> markSynced();
}

/// [LastSyncStamp] backed by a small JSON file in the app's support directory.
///
/// The file is named per local account, so switching viewers reads that
/// account's own stamp and never another account's. Every I/O failure degrades
/// to "never synced", which makes the next page entry pull from the cloud —
/// losing the stamp must never lose freshness.
class FileLastSyncStamp implements LastSyncStamp {
  FileLastSyncStamp({
    Future<Directory> Function()? resolveDirectory,
    DateTime Function()? now,
  }) : _resolveDirectory = resolveDirectory ?? getApplicationSupportDirectory,
       _now = now ?? DateTime.now;

  final Future<Directory> Function() _resolveDirectory;
  final DateTime Function() _now;

  // Resolved per call instead of cached: the account scope can change while
  // the app runs (sign-in, e-mail change), and a cached path would keep
  // reading the previous account's stamp.

  Future<File> _file() async {
    final directory = await _resolveDirectory();
    // AccountDataScope.key() mixes the account into the name with a SHA-256
    // suffix, which is a safe cross-platform file name.
    return File(
      '${directory.path}${Platform.pathSeparator}'
      '${AccountDataScope.key('mj_last_sync')}.json',
    );
  }

  @override
  Future<DateTime?> lastSyncAt() async {
    try {
      final raw = await _file().then((file) => file.readAsString());
      final map = jsonDecode(raw);
      if (map is! Map<String, dynamic>) return null;
      return DateTime.tryParse(map['syncedAt']?.toString() ?? '');
    } catch (e) {
      debugPrint('[LastSync] stamp read failed: $e');
      return null;
    }
  }

  @override
  Future<void> markSynced() async {
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({
          'schemaVersion': 1,
          'syncedAt': _now().toUtc().toIso8601String(),
        }),
        flush: true,
      );
    } catch (e) {
      debugPrint('[LastSync] stamp write failed: $e');
    }
  }
}
