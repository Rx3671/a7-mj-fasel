import 'dart:convert';

import 'package:crypto/crypto.dart' as sha;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/local_backup_service.dart';
import 'package:fasel_plus/services/playback_sync_queue.dart';
import 'package:fasel_plus/services/watchlist_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    AccountDataScope.resetForTest();
    PlaybackSyncQueue.resetForTest();
  });

  Future<void> select(String email) async {
    await AccountDataScope.activate(email);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'local_account',
      jsonEncode({'email': email, 'name': 'Viewer'}),
    );
    await prefs.setBool('local_account_signed_in', true);
    PlaybackSyncQueue.resetForAccountChange();
  }

  Future<void> add(String name) => WatchlistStore.restore({
    'url': '/$name',
    'title': name,
    'at': DateTime.now().toUtc().toIso8601String(),
  });

  test('guest sessions do not write automatic backups', () async {
    SharedPreferences.setMockInitialValues({
      'local_account': jsonEncode({
        'email': 'old@example.com',
        'name': 'Viewer',
        'activated': true,
      }),
      'local_account_signed_in': false,
    });

    await LocalBackupService.instance.backupNow();

    expect(await const FlutterSecureStorage().readAll(), isEmpty);
  });

  test(
    'protected backups retain separate snapshots for multiple viewers',
    () async {
      await select('a@example.com');
      await add('A film');
      await LocalBackupService.instance.backupNow();
      await select('b@example.com');
      expect(await LocalBackupService.instance.restoreNow(), isFalse);
      expect(await WatchlistStore.rawItems(), isEmpty);
      await add('B film');
      await LocalBackupService.instance.backupNow();
      await WatchlistStore.clear();
      expect(await LocalBackupService.instance.restoreNow(), isTrue);
      expect((await WatchlistStore.rawItems()).single['title'], 'B film');
      await select('a@example.com');
      await WatchlistStore.clear();
      expect(await LocalBackupService.instance.restoreNow(), isTrue);
      expect((await WatchlistStore.rawItems()).single['title'], 'A film');
    },
  );

  test(
    'account deletion clears its protected backup without clearing others',
    () async {
      await select('a@example.com');
      await add('A film');
      await LocalBackupService.instance.backupNow();
      await select('b@example.com');
      await add('B film');
      await LocalBackupService.instance.backupNow();
      await LocalBackupService.instance.clearCurrentAccountBackup();
      await WatchlistStore.clear();
      expect(await LocalBackupService.instance.restoreNow(), isFalse);
      await select('a@example.com');
      await WatchlistStore.clear();
      expect(await LocalBackupService.instance.restoreNow(), isTrue);
      expect((await WatchlistStore.rawItems()).single['title'], 'A film');
    },
  );

  test('legacy backup is rejected without matching account identity', () async {
    final body = jsonEncode({
      'account': {'email': 'a@example.com'},
      'watchlist': [
        {'url': '/private', 'title': 'A film'},
      ],
    });
    FlutterSecureStorage.setMockInitialValues({
      'mj_local_backup_v1': jsonEncode({
        'body': body,
        'sha256': sha.sha256.convert(utf8.encode(body)).toString(),
      }),
    });
    await select('b@example.com');
    expect(await LocalBackupService.instance.restoreNow(), isFalse);
    expect(await WatchlistStore.rawItems(), isEmpty);
    await select('a@example.com');
    expect(await LocalBackupService.instance.restoreNow(), isTrue);
    expect((await WatchlistStore.rawItems()).single['title'], 'A film');
  });
}
