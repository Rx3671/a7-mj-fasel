import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/playback_sync_queue.dart';
import 'package:fasel_plus/services/account_data_scope.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> entry(int positionMs) => {
    'key': 'film|0|0',
    'title': 'Film',
    'series': false,
    'pos': positionMs,
    'dur': 6000000,
    'at': DateTime.now().toUtc().toIso8601String(),
  };

  Future<String?> storedRaw() async => (await SharedPreferences.getInstance())
      .getString(AccountDataScope.key(PlaybackSyncQueue.prefsKey));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PlaybackSyncQueue.resetForTest();
  });

  tearDown(PlaybackSyncQueue.resetForTest);

  test('queues an entry and writes the local record', () async {
    final queue = PlaybackSyncQueue.instance;
    expect(await queue.hasPending, isFalse);

    final seq = await queue.put(
      kind: PlaybackSyncQueue.kindResume,
      entryKey: 'film|0|0',
      entry: entry(400000),
    );

    expect(seq, 1);
    expect(await queue.hasPending, isTrue);
    expect(await storedRaw(), contains('film|0|0'));
  });

  test('survives a restart', () async {
    await PlaybackSyncQueue.instance.put(
      kind: PlaybackSyncQueue.kindResume,
      entryKey: 'film|0|0',
      entry: entry(400000),
    );

    PlaybackSyncQueue.resetForTest();

    expect(await PlaybackSyncQueue.instance.hasPending, isTrue);
    final pending = await PlaybackSyncQueue.instance.pending;
    expect(pending.single.entryKey, 'film|0|0');
    expect(pending.single.kind, PlaybackSyncQueue.kindResume);
  });

  test(
    'clears only confirmed entries and removes the record when empty',
    () async {
      final queue = PlaybackSyncQueue.instance;
      await queue.put(
        kind: PlaybackSyncQueue.kindResume,
        entryKey: 'a',
        entry: entry(300000),
      );
      final first = await queue.seq;
      await queue.put(
        kind: PlaybackSyncQueue.kindResume,
        entryKey: 'b',
        entry: entry(600000),
      );

      await queue.clearUpTo(first);
      expect((await queue.pending).single.entryKey, 'b');

      await queue.clearUpTo(await queue.seq);
      expect(await queue.hasPending, isFalse);
      expect(await storedRaw(), isNull);
    },
  );

  test('a save during a sync keeps its sequence and stays queued', () async {
    final queue = PlaybackSyncQueue.instance;
    await queue.put(
      kind: PlaybackSyncQueue.kindResume,
      entryKey: 'a',
      entry: entry(300000),
    );
    final captured = await queue.seq;
    await queue.put(
      kind: PlaybackSyncQueue.kindResume,
      entryKey: 'b',
      entry: entry(600000),
    );

    await queue.clearUpTo(captured);

    expect((await queue.pending).single.entryKey, 'b');
    expect(await queue.seq, greaterThan(captured));
  });

  test('the two stores are kept apart', () async {
    final queue = PlaybackSyncQueue.instance;
    await queue.put(
      kind: PlaybackSyncQueue.kindResume,
      entryKey: 'film|0|0',
      entry: entry(300000),
    );
    await queue.put(
      kind: PlaybackSyncQueue.kindFinished,
      entryKey: 'film|0|0',
      entry: entry(0),
    );

    final pending = await queue.pending;
    expect(pending, hasLength(2));
    expect(pending.map((e) => e.kind).toSet(), {
      PlaybackSyncQueue.kindResume,
      PlaybackSyncQueue.kindFinished,
    });
  });

  test('a corrupt record is ignored and rebuilt on the next save', () async {
    SharedPreferences.setMockInitialValues({
      AccountDataScope.key(PlaybackSyncQueue.prefsKey): '{not json',
    });
    PlaybackSyncQueue.resetForTest();

    expect(await PlaybackSyncQueue.instance.hasPending, isFalse);

    await PlaybackSyncQueue.instance.put(
      kind: PlaybackSyncQueue.kindResume,
      entryKey: 'film|0|0',
      entry: entry(300000),
    );
    expect(await PlaybackSyncQueue.instance.hasPending, isTrue);
  });

  test('clearing entries keeps the sequence moving', () async {
    final queue = PlaybackSyncQueue.instance;
    await queue.put(
      kind: PlaybackSyncQueue.kindResume,
      entryKey: 'a',
      entry: entry(300000),
    );
    await queue.clearEntries();
    expect(await queue.hasPending, isFalse);

    final seq = await queue.put(
      kind: PlaybackSyncQueue.kindResume,
      entryKey: 'b',
      entry: entry(600000),
    );
    expect(seq, greaterThan(1));
  });
}
