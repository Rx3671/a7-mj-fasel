import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/last_sync_stamp.dart';

void main() {
  group('DataRefreshPolicy', () {
    final now = DateTime.utc(2026, 12, 11, 9);

    DateTime minutesAgo(int minutes) =>
        now.subtract(Duration(minutes: minutes));

    test('pulls when nothing was ever synced', () {
      expect(
        DataRefreshPolicy.shouldSkipPull(
          lastSync: null,
          now: now,
          forced: false,
        ),
        isFalse,
      );
    });

    test('skips a pull inside the gap', () {
      expect(
        DataRefreshPolicy.shouldSkipPull(
          lastSync: minutesAgo(5),
          now: now,
          forced: false,
        ),
        isTrue,
      );
    });

    test('pulls once the gap has elapsed', () {
      expect(
        DataRefreshPolicy.shouldSkipPull(
          lastSync: minutesAgo(DataRefreshPolicy.minPullGap.inMinutes),
          now: now,
          forced: false,
        ),
        isFalse,
      );
      expect(
        DataRefreshPolicy.shouldSkipPull(
          lastSync: minutesAgo(60),
          now: now,
          forced: false,
        ),
        isFalse,
      );
    });

    test('a forced refresh never skips', () {
      expect(
        DataRefreshPolicy.shouldSkipPull(
          lastSync: minutesAgo(1),
          now: now,
          forced: true,
        ),
        isFalse,
      );
    });
  });

  late Directory sandbox;
  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('mj_last_sync_test');
    addTearDown(() async {
      if (await sandbox.exists()) {
        await sandbox.delete(recursive: true);
      }
      AccountDataScope.resetForTest();
    });
    SharedPreferences.setMockInitialValues({});
  });

  FileLastSyncStamp stampAt(DateTime Function() clock) =>
      FileLastSyncStamp(resolveDirectory: () async => sandbox, now: clock);

  File stampFile(FileLastSyncStamp stamp) => File(
    '${sandbox.path}${Platform.pathSeparator}'
    '${AccountDataScope.key('mj_last_sync')}.json',
  );

  group('FileLastSyncStamp', () {
    test('records and reads back the sync instant', () async {
      final stamped = DateTime.utc(2026, 12, 11, 9, 30);
      final stamp = stampAt(() => stamped);
      await stamp.markSynced();
      expect(await stamp.lastSyncAt(), stamped);
    });

    test('reports null before the first sync', () async {
      expect(await stampAt(() => DateTime.now()).lastSyncAt(), isNull);
    });

    test('a damaged file degrades to never-synced', () async {
      final stamp = stampAt(() => DateTime.now());
      await stamp.markSynced();
      await stampFile(stamp).writeAsString('{broken');
      expect(await stamp.lastSyncAt(), isNull);
    });

    test('unreadable directories degrade without throwing', () async {
      final stamp = FileLastSyncStamp(
        resolveDirectory: () async => fail('storage unavailable'),
      );
      expect(await stamp.lastSyncAt(), isNull);
      await expectLater(stamp.markSynced(), completes);
    });

    test('each account keeps its own stamp', () async {
      await AccountDataScope.activate('first@example.com');
      final first = stampAt(() => DateTime.utc(2026, 12, 11, 8));
      await first.markSynced();

      await AccountDataScope.activate('second@example.com');
      final second = stampAt(() => DateTime.utc(2026, 12, 11, 9));
      expect(await second.lastSyncAt(), isNull);
      await second.markSynced();
      expect(await second.lastSyncAt(), DateTime.utc(2026, 12, 11, 9));

      await AccountDataScope.activate('first@example.com');
      expect(await first.lastSyncAt(), DateTime.utc(2026, 12, 11, 8));
    });

    test('stores UTC and parses it back', () async {
      final local = DateTime(2026, 12, 11, 12); // naive local fixture
      final stamp = stampAt(() => local);
      await stamp.markSynced();
      final raw = await stampFile(
        stamp,
      ).readAsString().then((contents) => jsonDecode(contents));
      expect((raw as Map)['syncedAt'], local.toUtc().toIso8601String());
      expect(await stamp.lastSyncAt(), local.toUtc());
    });
  });
}
