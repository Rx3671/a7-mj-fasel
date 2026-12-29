import 'dart:async';

import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/models/watch_data.dart';
import 'package:fasel_plus/core/utils/api_cache.dart';
import 'package:fasel_plus/services/series_schedule_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final cache = ApiCache.instance;
  const key = 'test-catalogue|movies';
  const ttl = Duration(minutes: 1);
  final movie = Movie(title: '1993', imageUrl: '', contentUrl: '/title/1993');

  setUp(() => cache.invalidatePrefix('test-catalogue|'));
  tearDown(() => cache.invalidatePrefix('test-catalogue|'));

  test(
    'joins overlapping loads and serves fresh metadata from memory',
    () async {
      final response = Completer<List<Movie>>();
      var calls = 0;
      Future<List<Movie>> fetch() {
        calls++;
        return response.future;
      }

      final first = cache.load(key, ttl, fetch);
      final second = cache.load(key, ttl, fetch);
      response.complete([movie]);
      expect(await first, [movie]);
      expect(await second, [movie]);
      expect(await cache.load(key, ttl, fetch), [movie]);
      expect(calls, 1);
    },
  );

  test('ignores empty responses, direct playlists, and watch data', () {
    cache.put(key, <Movie>[], ttl);
    expect(cache.get<List<Movie>>(key), isNull);

    cache.put(key, [
      Movie(
        title: 'Unexpected HLS',
        imageUrl: '',
        contentUrl: 'https://example.test/video%2Em3u8?token=1',
      ),
    ], ttl);
    expect(cache.get<List<Movie>>(key), isNull);

    cache.put(key, WatchPageData(title: 'Watch page'), ttl);
    expect(cache.get<WatchPageData>(key), isNull);
  });

  test(
    'handles literal percent in search keys and rejects encoded playlists',
    () {
      expect(ApiCache.isCatalogueUrl('100%'), isTrue);
      expect(
        ApiCache.isCatalogueUrl('https://x/video%2E%6D3U8?token=%bad'),
        isFalse,
      );
    },
  );

  test(
    'a response from before invalidation cannot overwrite refreshed data',
    () async {
      final response = Completer<List<Movie>>();
      final pending = cache.load(key, ttl, () => response.future);

      cache.invalidatePrefix('test-catalogue|');
      await cache.load(key, ttl, () async => [movie]);
      response.complete([
        Movie(title: 'Old', imageUrl: '', contentUrl: '/title/old'),
      ]);
      await pending;

      expect(cache.get<List<Movie>>(key), [movie]);
    },
  );

  test(
    'caches app-specific schedule entries and coalesces preload work',
    () async {
      const scheduleKey = 'test-schedule|weekly';
      cache.invalidatePrefix('test-schedule|');
      addTearDown(() => cache.invalidatePrefix('test-schedule|'));

      final entry = SeriesScheduleEntry.create(
        title: 'مسلسل تجريبي',
        episode: 'الحلقة 8',
        posterUrl: 'https://example.test/poster.jpg',
        seriesUrl: 'https://example.test/series/demo',
        weekday: DateTime.monday,
      );
      final response = Completer<List<SeriesScheduleEntry>>();
      var calls = 0;
      Future<List<SeriesScheduleEntry>> fetch() {
        calls++;
        return response.future;
      }

      bool canCache(List<SeriesScheduleEntry> entries) => entries.every(
        (item) =>
            ApiCache.isCatalogueUrl(item.seriesUrl) &&
            ApiCache.isCatalogueUrl(item.posterUrl),
      );

      final first = cache.load<List<SeriesScheduleEntry>>(
        scheduleKey,
        ttl,
        fetch,
        cacheValidator: canCache,
      );
      final second = cache.load<List<SeriesScheduleEntry>>(
        scheduleKey,
        ttl,
        fetch,
        cacheValidator: canCache,
      );
      response.complete([entry]);

      expect(await first, [entry]);
      expect(await second, [entry]);
      expect(
        await cache.load<List<SeriesScheduleEntry>>(
          scheduleKey,
          ttl,
          fetch,
          cacheValidator: canCache,
        ),
        [entry],
      );
      expect(calls, 1);
    },
  );

  test('schedule validator rejects media URLs and retries the fetch', () async {
    const scheduleKey = 'test-schedule|invalid';
    cache.invalidatePrefix('test-schedule|');
    addTearDown(() => cache.invalidatePrefix('test-schedule|'));

    final invalidEntry = SeriesScheduleEntry.create(
      title: 'مسلسل تجريبي',
      episode: 'الحلقة 8',
      posterUrl: 'https://example.test/poster.jpg',
      seriesUrl: 'https://example.test/video.m3u8',
      weekday: DateTime.monday,
    );
    final validEntry = SeriesScheduleEntry.create(
      title: 'مسلسل آخر',
      episode: 'الحلقة 9',
      posterUrl: 'https://example.test/poster-2.jpg',
      seriesUrl: 'https://example.test/series/other',
      weekday: DateTime.tuesday,
    );
    var calls = 0;
    Future<List<SeriesScheduleEntry>> fetch() async {
      calls++;
      return calls == 1 ? [invalidEntry] : [validEntry];
    }

    bool canCache(List<SeriesScheduleEntry> entries) => entries.every(
      (item) =>
          ApiCache.isCatalogueUrl(item.seriesUrl) &&
          ApiCache.isCatalogueUrl(item.posterUrl),
    );

    expect(
      await cache.load<List<SeriesScheduleEntry>>(
        scheduleKey,
        ttl,
        fetch,
        cacheValidator: canCache,
      ),
      [invalidEntry],
    );
    expect(
      await cache.load<List<SeriesScheduleEntry>>(
        scheduleKey,
        ttl,
        fetch,
        cacheValidator: canCache,
      ),
      [validEntry],
    );
    expect(calls, 2);
  });
}
