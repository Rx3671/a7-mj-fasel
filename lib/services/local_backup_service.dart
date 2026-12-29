import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as sha;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'package:fasel_plus/services/account_data_scope.dart';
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
  static const String _fileKeyStore = 'mj_backup_file_key_v1';
  static const String _fileHeader = 'MJFASEL-BACKUP-1';
  static const int _version = 1;

  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  /// A backup belongs only to a signed-in, activated local account. The cached
  /// account may remain after sign-out, so checking only [current] is not enough.
  Future<LocalAccount?> _activeAccount() async {
    if (!await LocalAccountStore.isSignedIn()) return null;
    final account = await LocalAccountStore.current();
    final owner = account?.email.trim().toLowerCase();
    if (account == null ||
        !account.activated ||
        owner == null ||
        owner.isEmpty ||
        AccountDataScope.owner != owner) {
      return null;
    }
    return account;
  }

  /// Removes protected snapshots owned by the account being deleted.
  Future<void> clearCurrentAccountBackup() async {
    final owner = AccountDataScope.owner;
    if (owner == null) return;
    try {
      await _storage.delete(key: AccountDataScope.key(_key));
      final legacy = await _readVerified();
      final account = legacy?['account'];
      if (account is Map &&
          account['email']?.toString().trim().toLowerCase() == owner) {
        await _storage.delete(key: _key);
      }
    } catch (_) {
      debugPrint('[Backup] unable to clear protected backup');
    }
  }

  Future<void> backupNow() async {
    try {
      final account = await _activeAccount();
      if (account == null) return;
      final key = AccountDataScope.key(_key);
      final payload = await _buildPayload(account);
      final body = jsonEncode(payload);
      final envelope = jsonEncode({
        'sha256': sha.sha256.convert(utf8.encode(body)).toString(),
        'body': body,
      });
      await _storage.write(key: key, value: envelope);
      debugPrint('[Backup] local backup written');
    } catch (e) {
      debugPrint('[Backup] write failed: $e');
    }
  }

  Future<Map<String, dynamic>> _buildPayload(LocalAccount account) async {
    final owner = AccountDataScope.owner;
    if (owner != account.email.trim().toLowerCase()) {
      throw StateError('Account changed during backup');
    }
    final payload = <String, dynamic>{
      'v': _version,
      'at': DateTime.now().toUtc().toIso8601String(),
      'account': {
        'email': account.email,
        'name': account.name,
        'avatar': account.avatarUrl,
      },
      'resume': [
        for (final entry in await ResumeStore.forSync()) entry.toJson(),
      ],
      'finished': [
        for (final entry in await ResumeStore.finishedForSync()) entry.toJson(),
      ],
      'watchlist': await WatchlistStore.rawItems(),
    };
    if (AccountDataScope.owner != owner) {
      throw StateError('Account changed during backup');
    }
    return payload;
  }

  /// Creates an **encrypted** backup file and returns its path.
  ///
  /// AES-GCM with a 256-bit key kept in the platform keystore; the file itself
  /// is portable only after that key exists on the device. The header makes the
  /// format recognizable, and the GCM tag rejects any tampering.
  Future<String?> exportToFile() async {
    try {
      final account = await _activeAccount();
      if (account == null) return null;
      final body = jsonEncode(await _buildPayload(account));
      final sealed = await _encrypt(body);
      final dir = await getApplicationDocumentsDirectory();
      final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(
        RegExp(r'[:.]'),
        '-',
      );
      final file = File('${dir.path}/mj_tv_backup_$stamp.mjbackup');
      await file.writeAsString('$_fileHeader\n$sealed', flush: true);
      return file.path;
    } catch (e) {
      debugPrint('[Backup] export failed: $e');
      return null;
    }
  }

  Future<void> shareFile(String path) => SharePlus.instance.share(
    ShareParams(files: [XFile(path)], subject: 'نسخة احتياطية — MJTV'),
  );

  /// Restores an encrypted backup file the user picked from Files.
  Future<bool> importFromFile(String path) async {
    try {
      if (await _activeAccount() == null) return false;
      final raw = await File(path).readAsString();
      if (!raw.startsWith('$_fileHeader\n')) return false;
      final body = await _decrypt(raw.substring(_fileHeader.length + 1));
      final decoded = jsonDecode(body);
      if (decoded is! Map) return false;
      return await _restorePayload(Map<String, dynamic>.from(decoded));
    } catch (e) {
      debugPrint('[Backup] import failed: $e');
      return false;
    }
  }

  Future<bool> _restorePayload(Map<String, dynamic> decoded) async {
    // A backup belongs to the account that created it: restoring another
    // account's lists into this one would show the wrong viewer's data.
    final current = await _activeAccount();
    if (current == null) return false;
    final backupAccount = decoded['account'];
    final backupEmail = backupAccount is Map
        ? (backupAccount['email']?.toString() ?? '').trim().toLowerCase()
        : '';
    if (backupEmail.isEmpty ||
        backupEmail != current.email.trim().toLowerCase() ||
        AccountDataScope.owner != backupEmail) {
      debugPrint('[Backup] ignoring a backup that belongs to another account');
      return false;
    }
    for (final raw in _rows(decoded['finished'])) {
      if (AccountDataScope.owner != backupEmail) return false;
      await ResumeStore.restoreFinished(raw);
    }
    for (final raw in _rows(decoded['resume'])) {
      if (AccountDataScope.owner != backupEmail) return false;
      await ResumeStore.restore(raw);
    }
    for (final raw in _rows(decoded['watchlist'])) {
      if (AccountDataScope.owner != backupEmail) return false;
      await WatchlistStore.restore(raw);
    }
    return true;
  }

  Future<SecretKey> _fileKey() async {
    final stored = await _storage.read(key: _fileKeyStore);
    if (stored != null && stored.isNotEmpty) {
      return SecretKey(base64Decode(stored));
    }
    final key = await AesGcm.with256bits().newSecretKey();
    await _storage.write(
      key: _fileKeyStore,
      value: base64Encode(await key.extractBytes()),
    );
    return key;
  }

  Future<String> _encrypt(String body) async {
    final algorithm = AesGcm.with256bits();
    final box = await algorithm.encrypt(
      utf8.encode(body),
      secretKey: await _fileKey(),
    );
    return base64Encode([...box.nonce, ...box.cipherText, ...box.mac.bytes]);
  }

  Future<String> _decrypt(String encoded) async {
    final bytes = base64Decode(encoded);
    if (bytes.length <= 28) throw const FormatException('short backup');
    final nonce = bytes.sublist(0, 12);
    final mac = bytes.sublist(bytes.length - 16);
    final cipher = bytes.sublist(12, bytes.length - 16);
    final clear = await AesGcm.with256bits().decrypt(
      SecretBox(cipher, nonce: nonce, mac: Mac(mac)),
      secretKey: await _fileKey(),
    );
    return utf8.decode(clear);
  }

  /// Manual restore: merges the backup into the local stores.
  ///
  /// Every store's own restore keeps the newer record, so this cannot roll back
  /// fresher progress; it only fills what is missing.
  Future<bool> restoreNow() async {
    try {
      if (await _activeAccount() == null) return false;
      final decoded = await _readVerified();
      if (decoded == null) return false;
      final restored = await _restorePayload(decoded);
      if (restored) debugPrint('[Backup] local backup restored (manual)');
      return restored;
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
    if (await _activeAccount() == null) return false;
    final hasResume = (await ResumeStore.forSync()).isNotEmpty;
    final hasFinished = (await ResumeStore.finishedForSync()).isNotEmpty;
    final hasWatchlist = (await WatchlistStore.rawItems()).isNotEmpty;
    if (hasResume || hasFinished || hasWatchlist) return false;
    return restoreNow();
  }

  Future<Map<String, dynamic>?> _readVerified() async {
    final key = AccountDataScope.key(_key);
    // Keep legacy protected backups readable; _restorePayload validates owner.
    final raw = await _storage.read(key: key) ?? await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return null;
    final envelope = jsonDecode(raw);
    if (envelope is! Map) return null;
    final body = envelope['body'];
    final digest = envelope['sha256'];
    if (body is! String || digest is! String) return null;
    if (sha.sha256.convert(utf8.encode(body)).toString() != digest) {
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
