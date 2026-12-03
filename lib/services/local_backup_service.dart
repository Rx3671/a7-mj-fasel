import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:fasel_plus/services/local_account_store.dart';
import 'package:fasel_plus/services/resume_store.dart';
import 'package:fasel_plus/services/watchlist_store.dart';

/// On-device backup of everything Firebase mirrors.
///
/// The app is local-first, so the primary copy already lives on the device. This
/// is a second, **protected** copy in the platform keystore (Keychain/Keystore)
/// for the case where the Firestore mirror cannot be written or read at all —
/// clean installs, Firebase outages, deleted accounts — so watch positions,
/// finished titles, the watchlist and the profile name/avatar survive.
///
/// The payload is JSON plus a SHA-256 digest; a modified or corrupted backup is
/// rejected instead of being restored. Restore only fills an **empty** local
/// store, never overwrites newer progress.
class LocalBackupService {
  LocalBackupService._();
  static LocalBackupService instance = LocalBackupService._();

  static const String _key = 'mj_local_backup_v1';
  static const int _version = 1;

  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  Future<void> backupNow() async {
    try {
      final account = await LocalAccountStore.current();
      final payload = {
        'v': _version,
        'at': DateTime.now().toUtc().toIso8601String(),
        'account': account == null
            ? null
            : {
                'email': account.email,
                'name': account.name,
                'avatar': account.avatarUrl,
              },
        'resume': [
          for (final entry in await ResumeStore.forSync()) entry.toJson(),
        ],
        'finished': [
          for (final entry in await ResumeStore.finishedForSync())
            entry.toJson(),
        ],
        'watchlist': await WatchlistStore.rawItems(),
      };
      final body = jsonEncode(payload);
      final envelope = jsonEncode({
        'sha256': sha256.convert(utf8.encode(body)).toString(),
        'body': body,
      });
      await _storage.write(key: _key, value: envelope);
      debugPrint('[Backup] local backup written');
    } catch (e) {
      debugPrint('[Backup] write failed: $e');
    }
  }

  /// Manual restore: merges the backup into the local stores.
  ///
  /// Every store's own restore keeps the newer record, so this cannot roll back
  /// fresher progress; it only fills what is missing.
  Future<bool> restoreNow() async {
    try {
      final decoded = await _readVerified();
      if (decoded == null) return false;
      for (final raw in _rows(decoded['finished'])) {
        await ResumeStore.restoreFinished(raw);
      }
      for (final raw in _rows(decoded['resume'])) {
        await ResumeStore.restore(raw);
      }
      for (final raw in _rows(decoded['watchlist'])) {
        await WatchlistStore.restore(raw);
      }
      debugPrint('[Backup] local backup restored (manual)');
      return true;
    } catch (e) {
      debugPrint('[Backup] restore failed: $e');
      return false;
    }
  }

  /// Restores the backup only when the local stores are empty.
  ///
  /// Returns true when data was restored. Never touches an existing position, so
  /// a backup from another account cannot override fresher local progress.
  Future<bool> restoreIfEmpty() async {
    final hasResume = (await ResumeStore.forSync()).isNotEmpty;
    final hasFinished = (await ResumeStore.finishedForSync()).isNotEmpty;
    final hasWatchlist = (await WatchlistStore.rawItems()).isNotEmpty;
    if (hasResume || hasFinished || hasWatchlist) return false;
    return restoreNow();
  }

  Future<Map<String, dynamic>?> _readVerified() async {
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return null;
    final envelope = jsonDecode(raw);
    if (envelope is! Map) return null;
    final body = envelope['body'];
    final digest = envelope['sha256'];
    if (body is! String || digest is! String) return null;
    if (sha256.convert(utf8.encode(body)).toString() != digest) {
      debugPrint('[Backup] checksum mismatch, ignoring backup');
      return null;
    }
    final decoded = jsonDecode(body);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  }

  static Iterable<Map<String, dynamic>> _rows(Object? value) sync* {
    if (value is! List) return;
    for (final raw in value) {
      if (raw is Map) yield Map<String, dynamic>.from(raw);
    }
  }
}
