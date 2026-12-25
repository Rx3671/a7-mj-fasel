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

    test(
      'Shooflive resume retains episode identity rather than signed stream',
      () async {
        const episodeUrl = 'https://shooflive.watch/episode/esref-tek/servers/';
        await save(
          watched,
          url: episodeUrl,
          poster: 'https://shooflive.watch/poster.webp',
        );
        final entry = await ResumeStore.entryForWatchUrl(episodeUrl);
        expect(entry, isNotNull);
        expect(entry!.watchUrl, episodeUrl);
        expect(entry.positionMs, watched * 1000);
        expect(entry.season, 1);
        expect(entry.episode, 2);
        expect(entry.posterUrl, 'https://shooflive.watch/poster.webp');
        expect(entry.watchUrl, isNot(contains('.m3u8')));
      },
    );

    test('records a film as a film', () async {
      await save(watched, season: null, ep: null, isSeries: false);
      final entry = (await ResumeStore.all()).single;
      expect(entry.isSeries, isFalse);
    });

    test('a later save without a URL keeps the stored one', () async {
      await save(watched, url: 'https://site/watch/abc');
      await save(watched + 60);
      expect(
        (await ResumeStore.all()).single.watchUrl,
        'https://site/watch/abc',
      );
    });

    test(
      'finds the record by watch URL when the title card is cleaned',
      () async {
        await save(watched, url: 'https://site/watch/abc?b=2&a=1');
        // A server continue-watching card opens with a cleaned title and no
        // markers; the URL is the only reliable identity left.
        final found = await ResumeStore.entryForWatchUrl(
          'https://site/watch/abc?a=1&b=2',
        );
        expect(found, isNotNull);
        expect(found!.positionMs, watched * 1000);
        expect(found.title, title);
      },
    );

    test('the finished copy keeps the URL too', () async {
      await save(watched, url: 'https://site/watch/abc', poster: 'p.jpg');
      await ResumeStore.markFinished(title: title, season: 1, episode: 2);
      final done = (await ResumeStore.finished()).single;
      expect(done.watchUrl, 'https://site/watch/abc');
      expect(done.posterUrl, 'p.jpg');
    });

    test(
      'different watch URLs keep separate progress for unlabeled episodes',
      () async {
        await Future.wait([
          save(watched, season: null, ep: null, url: '/watch/one'),
          save(watched + 60, season: null, ep: null, url: '/watch/two'),
        ]);
        expect(await ResumeStore.all(), hasLength(2));
        expect(
          await ResumeStore.resumeFor(
            title: title,
            watchUrl: 'https://site/watch/two',
          ),
          const Duration(seconds: watched + 60),
        );
      },
    );

    test('old cloud progress cannot undo a removal', () async {
      await save(watched);
      final old = (await ResumeStore.all()).single;
      await ResumeStore.remove(old.key);
      await ResumeStore.restore(old.toJson());
      expect(await ResumeStore.all(), isEmpty);
      expect((await ResumeStore.forSync()).single.positionMs, 0);
    });

    test(
      'restoring an older completion preserves a newer playback position',
      () async {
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
        expect(
          completed.updatedAt.isAtSameMomentAs(oldCompletion.updatedAt),
          isTrue,
        );
      },
    );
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

    test(
      'records once five minutes is passed, with position and total',
      () async {
        await save(watched, total: 3000);
        final entries = await ResumeStore.all();
        expect(entries, hasLength(1));
        expect(entries.single.positionMs, watched * 1000);
        expect(entries.single.durationMs, 3000 * 1000);
        expect(entries.single.fraction, closeTo(watched / 3000, 0.001));
      },
    );

    test('keeps season, episode and poster for the list row', () async {
      await save(watched, season: 6, ep: 3, poster: 'https://cdn/p.jpg');
      final entry = (await ResumeStore.all()).single;
      expect(entry.season, 6);
      expect(entry.episode, 3);
      expect(entry.posterUrl, 'https://cdn/p.jpg');
      expect(entry.title, title);
    });

    test(
      'rewinding below five minutes does not erase saved progress',
      () async {
        await save(watched); // recorded at 6 min
        await save(30); // viewer rewinds to 30 s and closes
        final entries = await ResumeStore.all();
        expect(entries, hasLength(1));
        expect(entries.single.positionMs, watched * 1000);
      },
    );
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

    test('keeps the final position so the player can offer «إكمال»', () async {
      const lastPosition = Duration(minutes: 43, seconds: 20);
      const runtime = Duration(minutes: 45);
      await ResumeStore.markFinished(
        title: title,
        season: 1,
        episode: 2,
        position: lastPosition,
        duration: runtime,
      );

      final done = await ResumeStore.finishedEntryFor(
        title: title,
        season: 1,
        episode: 2,
      );
      expect(done, isNotNull);
      expect(done!.positionMs, lastPosition.inMilliseconds);
      expect(done.durationMs, runtime.inMilliseconds);
    });

    test(
      'watching again below the threshold clears the finished marker',
      () async {
        await ResumeStore.markFinished(
          title: title,
          season: 1,
          episode: 2,
          position: const Duration(minutes: 44),
          duration: const Duration(minutes: 45),
        );
        expect(
          await ResumeStore.finishedEntryFor(
            title: title,
            season: 1,
            episode: 2,
          ),
          isNotNull,
        );

        await save(watched); // 2 minutes: a re-watch, not a completion

        expect(
          await ResumeStore.finishedEntryFor(
            title: title,
            season: 1,
            episode: 2,
          ),
          isNull,
        );
        expect(await ResumeStore.finished(), isEmpty);
      },
    );
  });

  group('finished position rule (95 % watched)', () {
    const hour = Duration(hours: 1);
    const film90 = Duration(minutes: 90);

    test('threshold is 95 percent', () {
      expect(ResumeStore.finishedFraction, 0.95);
    });

    test('a 42-minute episode at 39:54 is finished', () {
      expect(
        ResumeStore.isFinishedPosition(
          const Duration(minutes: 39, seconds: 54),
          const Duration(minutes: 42),
        ),
        isTrue,
      );
    });

    test('a 42-minute episode at 39:30 is not finished', () {
      expect(
        ResumeStore.isFinishedPosition(
          const Duration(minutes: 39, seconds: 30),
          const Duration(minutes: 42),
        ),
        isFalse,
      );
    });

    test('a 90-minute film becomes finished at 85:30', () {
      expect(
        ResumeStore.isFinishedPosition(
          const Duration(minutes: 85, seconds: 30),
          film90,
        ),
        isTrue,
      );
      expect(
        ResumeStore.isFinishedPosition(const Duration(minutes: 85), film90),
        isFalse,
      );
    });

    test('reaching the exact end always counts', () {
      expect(ResumeStore.isFinishedPosition(hour, hour), isTrue);
    });

    test('the one-minute floor protects a freshly opened title', () {
      expect(ResumeStore.isFinishedPosition(Duration.zero, film90), isFalse);
      expect(
        ResumeStore.isFinishedPosition(const Duration(minutes: 2), film90),
        isFalse,
      );
    });

    test('a zero duration is never finished', () {
      expect(
        ResumeStore.isFinishedPosition(
          const Duration(minutes: 80),
          Duration.zero,
        ),
        isFalse,
      );
    });

    test('the next-episode cue is the same 95 % mark', () {
      const episode42 = Duration(minutes: 42);
      final cue = ResumeStore.nextEpisodeCue(episode42);
      expect(
        cue.inMilliseconds,
        (episode42.inMilliseconds * ResumeStore.finishedFraction).ceil(),
      );
      // The regression: the cue used to sit at 3 % of the duration, so any seek
      // past the opening seconds revealed «الحلقة التالية».
      expect(cue, greaterThan(const Duration(minutes: 39)));
      expect(
        ResumeStore.isFinishedPosition(cue, episode42),
        isTrue,
        reason: 'the hint and the finished mark must agree',
      );
      expect(
        ResumeStore.isFinishedPosition(
          cue - const Duration(seconds: 30),
          episode42,
        ),
        isFalse,
      );
    });

    test('a zero next-episode cue never triggers', () {
      expect(ResumeStore.nextEpisodeCue(Duration.zero), Duration.zero);
    });

    test('completion wins over a shorter advertised duration', () {
      const advertised = Duration(minutes: 50, seconds: 55);
      // The stream's last frame came at 49:10 while the metadata still claims
      // 50:55; the end must be stored as 100 %, not as an unfinished 96 %.
      const lastFrame = Duration(minutes: 49, seconds: 10);
      final saved = ResumeStore.savedEndPosition(
        completed: true,
        position: lastFrame,
        duration: advertised,
      );
      expect(saved, advertised);
      expect(ResumeStore.isFinishedPosition(saved, advertised), isTrue);
    });

    test('a paused position is kept as is', () {
      const position = Duration(minutes: 12);
      const duration = Duration(minutes: 42);
      expect(
        ResumeStore.savedEndPosition(
          completed: false,
          position: position,
          duration: duration,
        ),
        position,
      );
    });

    test('completion with no duration keeps the raw position', () {
      const position = Duration(minutes: 2);
      expect(
        ResumeStore.savedEndPosition(
          completed: true,
          position: position,
          duration: Duration.zero,
        ),
        position,
      );
    });
  });

  group('list and limits', () {
    test('continue-watching projection keeps only newest episode per series', () {
      ResumeEntry entry({
        required int season,
        required int episode,
        required DateTime updatedAt,
        bool isSeries = true,
      }) => ResumeEntry(
        key: ResumeStore.buildKey('Shoof series', season, episode),
        title: 'Shoof series',
        season: season,
        episode: episode,
        watchUrl: 'https://shooflive.watch/episode/sea-$episode/servers/',
        isSeries: isSeries,
        positionMs: 120000,
        durationMs: 2400000,
        updatedAt: updatedAt,
      );

      final older = entry(season: 1, episode: 2, updatedAt: DateTime(2026));
      final newest = entry(season: 1, episode: 3, updatedAt: DateTime(2026, 2));
      final sameNameFilm = entry(
        season: 0,
        episode: 0,
        updatedAt: DateTime(2026, 3),
        isSeries: false,
      );

      final rows = ResumeStore.latestPerTitle([older, newest, sameNameFilm]);

      expect(rows, hasLength(2));
      expect(rows.first, sameNameFilm);
      expect(rows.last, newest);
    });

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
