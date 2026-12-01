import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/resume_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ResumeStore.clear();
  });

  const title = 'Breaking Bad';

  /// Anything at or past the one-minute mark counts as real progress.
  const watched = 2 * 60; // 120 s

  Future<void> save(
    int seconds, {
    int total = 3000,
    int? season = 1,
    int? ep = 2,
    String? poster,
    String? url,
    bool isSeries = true,
  }) => ResumeStore.save(
    title: title,
    season: season,
    episode: ep,
    posterUrl: poster,
    watchUrl: url,
    isSeries: isSeries,
    position: Duration(seconds: seconds),
    duration: Duration(seconds: total),
  );

  // Without the playable URL the home card cannot resume; it could only open the
  // details page, and a film was reopened as an episode.
  group('playable identity', () {
    test('keeps the watch URL and the series flag', () async {
      await save(watched, url: 'https://site/watch/abc?episode_id=7');
      final entry = (await ResumeStore.all()).single;
      expect(entry.watchUrl, 'https://site/watch/abc?episode_id=7');
      expect(entry.isSeries, isTrue);
    });

    test('records a film as a film', () async {
      await save(watched, season: null, ep: null, isSeries: false);
      final entry = (await ResumeStore.all()).single;
      expect(entry.isSeries, isFalse);
    });

    test('a later save without a URL keeps the stored one', () async {
      await save(watched, url: 'https://site/watch/abc');
      await save(watched + 60);
      expect((await ResumeStore.all()).single.watchUrl, 'https://site/watch/abc');
    });

    test('the finished copy keeps the URL too', () async {
      await save(watched, url: 'https://site/watch/abc', poster: 'p.jpg');
      await ResumeStore.markFinished(title: title, season: 1, episode: 2);
      final done = (await ResumeStore.finished()).single;
      expect(done.watchUrl, 'https://site/watch/abc');
      expect(done.posterUrl, 'p.jpg');
    });

    test('different watch URLs keep separate progress for unlabeled episodes', () async {
      await Future.wait([
        save(watched, season: null, ep: null, url: '/watch/one'),
        save(watched + 60, season: null, ep: null, url: '/watch/two'),
      ]);
      expect(await ResumeStore.all(), hasLength(2));
      expect(
        await ResumeStore.resumeFor(title: title, watchUrl: 'https://site/watch/two'),
        const Duration(seconds: watched + 60),
      );
    });

    test('old cloud progress cannot undo a removal', () async {
      await save(watched);
      final old = (await ResumeStore.all()).single;
      await ResumeStore.remove(old.key);
      await ResumeStore.restore(old.toJson());
      expect(await ResumeStore.all(), isEmpty);
      expect((await ResumeStore.forSync()).single.positionMs, 0);
    });

    test('restoring an older completion preserves a newer playback position', () async {
      final oldCompletion = ResumeEntry(
        key: ResumeStore.buildKey(title, null, null),
        title: title,
        isSeries: false,
        watchUrl: '/watch/film',
        positionMs: 0,
        durationMs: 0,
        updatedAt: DateTime.now().subtract(const Duration(days: 1)),
      );
      await save(watched, season: null, ep: null, isSeries: false);
      await ResumeStore.restoreFinished(oldCompletion.toJson());
      expect((await ResumeStore.all()).single.positionMs, watched * 1000);
      final completed = (await ResumeStore.finished()).single;
      expect(completed.isSeries, isFalse);
      expect(completed.watchUrl, '/watch/film');
      expect(completed.updatedAt.isAtSameMomentAs(oldCompletion.updatedAt), isTrue);
    });
  });

  group('key', () {
    test('is stable for the same title, season and episode', () {
      expect(
        ResumeStore.buildKey(title, 1, 2),
        ResumeStore.buildKey(title, 1, 2),
      );
    });

    test('differs per episode and per season', () {
      expect(
        ResumeStore.buildKey(title, 1, 2),
        isNot(ResumeStore.buildKey(title, 1, 3)),
      );
      expect(
        ResumeStore.buildKey(title, 1, 2),
        isNot(ResumeStore.buildKey(title, 2, 2)),
      );
    });

    test('ignores case and extra spaces in the title', () {
      expect(
        ResumeStore.buildKey('  Breaking   BAD ', 1, 2),
        ResumeStore.buildKey(title, 1, 2),
      );
    });
  });

  group('one-minute threshold', () {
    test('is one minute', () {
      expect(ResumeStore.minMs, 60 * 1000);
    });

    test('nothing is recorded under one minute', () async {
      await save(30); // 30 s
      expect(await ResumeStore.all(), isEmpty);
      expect(
        await ResumeStore.resumeFor(title: title, season: 1, episode: 2),
        isNull,
      );
    });

    test('records once five minutes is passed, with position and total',
        () async {
      await save(watched, total: 3000);
      final entries = await ResumeStore.all();
      expect(entries, hasLength(1));
      expect(entries.single.positionMs, watched * 1000);
      expect(entries.single.durationMs, 3000 * 1000);
      expect(entries.single.fraction, closeTo(watched / 3000, 0.001));
    });

    test('keeps season, episode and poster for the list row', () async {
      await save(watched, season: 6, ep: 3, poster: 'https://cdn/p.jpg');
      final entry = (await ResumeStore.all()).single;
      expect(entry.season, 6);
      expect(entry.episode, 3);
      expect(entry.posterUrl, 'https://cdn/p.jpg');
      expect(entry.title, title);
    });

    test('rewinding below five minutes does not erase saved progress',
        () async {
      await save(watched); // recorded at 6 min
      await save(30); // viewer rewinds to 30 s and closes
      final entries = await ResumeStore.all();
      expect(entries, hasLength(1));
      expect(entries.single.positionMs, watched * 1000);
    });
  });

  group('resume', () {
    test('returns the stored position for the matching episode', () async {
      await save(watched);
      final pos = await ResumeStore.resumeFor(
        title: title,
        season: 1,
        episode: 2,
      );
      expect(pos, const Duration(seconds: watched));
    });

    test('does not leak between episodes', () async {
      await save(watched);
      expect(
        await ResumeStore.resumeFor(title: title, season: 1, episode: 3),
        isNull,
      );
    });

    test('ignores a nearly finished title', () async {
      await save(2950);
      expect(
        await ResumeStore.resumeFor(title: title, season: 1, episode: 2),
        isNull,
      );
    });

    test('movies (no season/episode) resume too', () async {
      await save(watched, season: null, ep: null);
      final pos = await ResumeStore.resumeFor(title: title);
      expect(pos, const Duration(seconds: watched));
    });
  });

  group('enabled switch', () {
    test('is on by default and can be turned off', () async {
      expect(await ResumeStore.isEnabled(), isTrue);
      await save(watched);
      await ResumeStore.setEnabled(false);
      expect(
        await ResumeStore.resumeFor(title: title, season: 1, episode: 2),
        isNull,
      );
      await ResumeStore.setEnabled(true);
      expect(
        await ResumeStore.resumeFor(title: title, season: 1, episode: 2),
        isNotNull,
      );
    });
  });

  group('finished (تمت مشاهدتها)', () {
    test('markFinished moves a title out of continue-watching', () async {
      await save(watched);
      expect(await ResumeStore.all(), hasLength(1));

      await ResumeStore.markFinished(
        title: title,
        season: 1,
        episode: 2,
        posterUrl: 'https://cdn/p.jpg',
      );

      expect(await ResumeStore.all(), isEmpty, reason: 'resume point dropped');
      final done = await ResumeStore.finished();
      expect(done, hasLength(1));
      expect(done.single.title, title);
      expect(done.single.season, 1);
      expect(done.single.episode, 2);
      expect(done.single.posterUrl, 'https://cdn/p.jpg');
    });

    test('markFinished works even when nothing was saved first', () async {
      await ResumeStore.markFinished(title: title);
      expect(await ResumeStore.finished(), hasLength(1));
    });

    test('unmarkFinished puts it back to nothing', () async {
      await ResumeStore.markFinished(title: title, season: 1, episode: 2);
      final key = ResumeStore.buildKey(title, 1, 2);
      await ResumeStore.unmarkFinished(key);
      expect(await ResumeStore.finished(), isEmpty);
    });
  });

  group('finished position rule (13 minutes remaining)', () {
    const hour = Duration(hours: 1);
    const film90 = Duration(minutes: 90);

    test('threshold is thirteen minutes', () {
      expect(ResumeStore.finishedRemaining, const Duration(minutes: 13));
    });

    test('a 90-minute film at 13 minutes remaining is finished', () {
      expect(
        ResumeStore.isFinishedPosition(
          film90 - const Duration(minutes: 13),
          film90,
        ),
        isTrue,
      );
    });

    test('a 90-minute film at 14 minutes remaining is not finished', () {
      expect(
        ResumeStore.isFinishedPosition(
          film90 - const Duration(minutes: 14),
          film90,
        ),
        isFalse,
      );
    });

    test('an episode at 12 minutes remaining is finished', () {
      expect(
        ResumeStore.isFinishedPosition(
          hour - const Duration(minutes: 12),
          hour,
        ),
        isTrue,
      );
    });

    test('the midpoint guard protects short clips', () {
      const clip = Duration(minutes: 15);
      // 5 minutes in: 10 remain, but only a third watched.
      expect(
        ResumeStore.isFinishedPosition(
          const Duration(minutes: 5),
          clip,
        ),
        isFalse,
      );
    });

    test('the five-minute floor protects a freshly opened title', () {
      expect(
        ResumeStore.isFinishedPosition(Duration.zero, film90),
        isFalse,
      );
      expect(
        ResumeStore.isFinishedPosition(const Duration(minutes: 2), film90),
        isFalse,
      );
    });

    test('a zero duration is never finished', () {
      expect(
        ResumeStore.isFinishedPosition(const Duration(minutes: 80), Duration.zero),
        isFalse,
      );
    });
  });

  group('list and limits', () {
    test('save replaces the previous position for the same key', () async {
      await save(watched);
      await save(watched + 60);
      expect(await ResumeStore.all(), hasLength(1));
      expect(
        await ResumeStore.resumeFor(title: title, season: 1, episode: 2),
        const Duration(seconds: watched + 60),
      );
    });

    test('lists unfinished entries and drops finished ones', () async {
      await save(watched);
      await save(2990, ep: 3); // finished
      final all = await ResumeStore.all();
      expect(all, hasLength(1));
      expect(all.first.episode, 2);
    });

    test('remove deletes one entry', () async {
      await save(watched);
      await ResumeStore.remove(ResumeStore.buildKey(title, 1, 2));
      expect(await ResumeStore.all(), isEmpty);
    });

    test('caps the store at the maximum', () async {
      for (var i = 0; i < ResumeStore.maxEntries + 5; i++) {
        await ResumeStore.save(
          title: 'Title $i',
          position: const Duration(seconds: watched),
          duration: const Duration(seconds: 3000),
        );
      }
      expect(
        (await ResumeStore.all()).length,
        lessThanOrEqualTo(ResumeStore.maxEntries),
      );
    });
  });
}
