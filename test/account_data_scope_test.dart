import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/playback_sync_queue.dart';
import 'package:fasel_plus/services/resume_store.dart';
import 'package:fasel_plus/services/watchlist_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AccountDataScope.resetForTest();
    await AccountDataScope.initialize();
    PlaybackSyncQueue.resetForTest();
  });

  tearDown(() async {
    await ResumeStore.flushPendingWrites();
    await WatchlistStore.flushPendingWrites();
    await PlaybackSyncQueue.instance.flush();
    PlaybackSyncQueue.resetForTest();
    AccountDataScope.resetForTest();
  });

  test('each account retains its own local lists and pending queue', () async {
    await AccountDataScope.activate('account-a@example.com');
    await WatchlistStore.add(
      contentUrl: '/movie/account-a',
      title: 'Account A film',
    );
    await ResumeStore.save(
      title: 'Account A episode',
      season: 1,
      episode: 2,
      watchUrl: '/watch/account-a',
      position: const Duration(minutes: 6),
      duration: const Duration(minutes: 40),
    );

    expect(await PlaybackSyncQueue.instance.hasPending, isTrue);
    await ResumeStore.flushPendingWrites();
    await WatchlistStore.flushPendingWrites();
    await PlaybackSyncQueue.instance.flush();

    await AccountDataScope.activate('account-b@example.com');
    PlaybackSyncQueue.resetForAccountChange();

    expect(await WatchlistStore.rawItems(), isEmpty);
    expect(await ResumeStore.forSync(), isEmpty);
    expect(await PlaybackSyncQueue.instance.hasPending, isFalse);

    await WatchlistStore.add(
      contentUrl: '/movie/account-b',
      title: 'Account B film',
    );
    await ResumeStore.save(
      title: 'Account B episode',
      season: 1,
      episode: 2,
      watchUrl: '/watch/account-b',
      position: const Duration(minutes: 6),
      duration: const Duration(minutes: 40),
    );
    await ResumeStore.flushPendingWrites();
    await WatchlistStore.flushPendingWrites();
    await PlaybackSyncQueue.instance.flush();

    await AccountDataScope.activate('account-a@example.com');
    PlaybackSyncQueue.resetForAccountChange();

    expect(
      (await WatchlistStore.rawItems()).map((item) => item['title']),
      contains('Account A film'),
    );
    expect(
      (await ResumeStore.forSync()).map((entry) => entry.title),
      contains('Account A episode'),
    );
    expect(await PlaybackSyncQueue.instance.hasPending, isTrue);

    await AccountDataScope.activate('account-b@example.com');
    PlaybackSyncQueue.resetForAccountChange();
    expect(
      (await WatchlistStore.rawItems()).map((item) => item['title']),
      contains('Account B film'),
    );
    expect(
      (await ResumeStore.forSync()).map((entry) => entry.title),
      contains('Account B episode'),
    );
    expect(await PlaybackSyncQueue.instance.hasPending, isTrue);
  });

  test(
    'restart reconciles cached viewer after an interrupted account switch',
    () async {
      SharedPreferences.setMockInitialValues({
        'local_data_owner': 'previous@example.com',
        'local_account': jsonEncode({'email': 'next@example.com'}),
        'local_watchlist': jsonEncode({
          '/old': {'url': '/old', 'title': 'Previous viewer'},
        }),
      });
      AccountDataScope.resetForTest();
      await AccountDataScope.initialize();
      expect(AccountDataScope.owner, 'next@example.com');
      expect(await WatchlistStore.rawItems(), isEmpty);
      await AccountDataScope.activate('previous@example.com');
      expect(
        (await WatchlistStore.rawItems()).single['title'],
        'Previous viewer',
      );
    },
  );

  test(
    'next episode keeps outgoing completion and incoming resume queued',
    () async {
      await AccountDataScope.activate('viewer@example.com');
      await ResumeStore.markFinished(
        title: 'Series',
        season: 1,
        episode: 1,
        watchUrl: '/watch/series?episode_id=1',
        position: const Duration(minutes: 40),
        duration: const Duration(minutes: 40),
      );
      await ResumeStore.save(
        title: 'Series',
        season: 1,
        episode: 2,
        watchUrl: '/watch/series?episode_id=2',
        position: const Duration(minutes: 6),
        duration: const Duration(minutes: 40),
      );
      expect((await ResumeStore.finished()).single.episode, 1);
      expect((await ResumeStore.all()).single.episode, 2);
      final queue = await PlaybackSyncQueue.instance.pending;
      expect(
        queue.any(
          (row) =>
              row.kind == PlaybackSyncQueue.kindFinished &&
              row.entry['episode'] == 1,
        ),
        isTrue,
      );
      expect(
        queue.any(
          (row) =>
              row.kind == PlaybackSyncQueue.kindResume &&
              row.entry['episode'] == 2,
        ),
        isTrue,
      );
      await AccountDataScope.activate('other@example.com');
      PlaybackSyncQueue.resetForAccountChange();
      expect(await ResumeStore.all(), isEmpty);
      expect(await ResumeStore.finished(), isEmpty);
      expect(await PlaybackSyncQueue.instance.pending, isEmpty);
      await AccountDataScope.activate('viewer@example.com');
      PlaybackSyncQueue.resetForAccountChange();
      expect((await ResumeStore.finished()).single.episode, 1);
      expect((await ResumeStore.all()).single.episode, 2);
      expect(await PlaybackSyncQueue.instance.hasPending, isTrue);
    },
  );

  test('unowned legacy data is not assigned to a new account', () async {
    SharedPreferences.setMockInitialValues({
      'local_watchlist': jsonEncode({
        '/orphan': {'url': '/orphan', 'title': 'Unknown owner'},
      }),
    });
    AccountDataScope.resetForTest();
    await AccountDataScope.activate('new@example.com');
    expect(await WatchlistStore.rawItems(), isEmpty);
    expect(
      (await SharedPreferences.getInstance()).containsKey('local_watchlist'),
      isTrue,
    );
  });

  test(
    'cached login identifies legacy owner before a different sign-in',
    () async {
      SharedPreferences.setMockInitialValues({
        'local_account': jsonEncode({'email': 'Owner@Example.com'}),
        'local_watchlist': jsonEncode({
          '/legacy': {'url': '/legacy', 'title': 'Owned film'},
        }),
      });
      AccountDataScope.resetForTest();
      await AccountDataScope.initialize();
      expect(AccountDataScope.owner, 'owner@example.com');
      await AccountDataScope.activate('new@example.com');
      expect(await WatchlistStore.rawItems(), isEmpty);
      await AccountDataScope.activate('owner@example.com');
      expect((await WatchlistStore.rawItems()).single['title'], 'Owned film');
    },
  );

  test(
    'recorded owner keeps legacy data when another account signs in',
    () async {
      SharedPreferences.setMockInitialValues({
        'local_data_owner': 'first@example.com',
        'local_watchlist': jsonEncode({
          '/movie/legacy': {
            'url': '/movie/legacy',
            'title': 'Legacy film',
            'at': DateTime.utc(2026).toIso8601String(),
          },
        }),
      });
      AccountDataScope.resetForTest();
      await AccountDataScope.initialize();

      await AccountDataScope.activate('first@example.com');

      expect((await WatchlistStore.rawItems()).single['title'], 'Legacy film');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('local_watchlist'), isFalse);
      expect(
        prefs.containsKey(AccountDataScope.key('local_watchlist')),
        isTrue,
      );

      await AccountDataScope.activate('second@example.com');
      PlaybackSyncQueue.resetForAccountChange();
      expect(await WatchlistStore.rawItems(), isEmpty);
    },
  );
}
