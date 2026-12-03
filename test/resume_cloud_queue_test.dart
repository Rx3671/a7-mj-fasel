import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/playback_sync_queue.dart';
import 'package:fasel_plus/services/resume_store.dart';

/// The local store and the upload queue must disagree in exactly one place: a
/// short watch is saved locally but never queued for Firestore.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const title = 'Film';
  const watchUrl = '/watch/film';
  const total = Duration(minutes: 90);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PlaybackSyncQueue.resetForTest();
    await ResumeStore.clear();
  });

  tearDown(PlaybackSyncQueue.resetForTest);

  Future<void> save(Duration position) => ResumeStore.save(
    title: title,
    isSeries: false,
    watchUrl: watchUrl,
    position: position,
    duration: total,
  );

  test('nothing is queued during the first five minutes', () async {
    await save(const Duration(minutes: 4, seconds: 30));

    expect(await PlaybackSyncQueue.instance.hasPending, isFalse);
    expect(
      await ResumeStore.resumeFor(
        title: title,
        watchUrl: watchUrl,
        isSeries: false,
      ),
      const Duration(minutes: 4, seconds: 30),
      reason: 'local resume still works below the cloud floor',
    );
  });

  test('crossing five minutes queues the position for upload', () async {
    await save(const Duration(minutes: 6));

    expect(await PlaybackSyncQueue.instance.hasPending, isTrue);
    final pending = (await PlaybackSyncQueue.instance.pending).single;
    expect(pending.kind, PlaybackSyncQueue.kindResume);
    expect(
      (pending.entry['pos'] as num).toInt(),
      const Duration(minutes: 6).inMilliseconds,
    );
  });

  test('a removal is queued even without new progress', () async {
    await save(const Duration(minutes: 6));
    final key = (await ResumeStore.all()).single.key;
    await ResumeStore.remove(key);

    final pending = await PlaybackSyncQueue.instance.pending;
    expect(pending.any((e) => (e.entry['pos'] as num).toInt() == 0), isTrue);
  });

  test('finishing a title queues the finished record', () async {
    await save(const Duration(minutes: 80));
    await ResumeStore.markFinished(
      title: title,
      watchUrl: watchUrl,
      isSeries: false,
    );

    final pending = await PlaybackSyncQueue.instance.pending;
    expect(
      pending.any((e) => e.kind == PlaybackSyncQueue.kindFinished),
      isTrue,
    );
  });

  test('clearing the local store clears the upload queue too', () async {
    await save(const Duration(minutes: 6));
    expect(await PlaybackSyncQueue.instance.hasPending, isTrue);

    await ResumeStore.clear();

    expect(await PlaybackSyncQueue.instance.hasPending, isFalse);
  });
}
