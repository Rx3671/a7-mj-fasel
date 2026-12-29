import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fasel_plus/core/utils/api_cache.dart';
import 'package:fasel_plus/services/series_schedule_service.dart';
import 'package:fasel_plus/services/shooflive_service.dart';

void main() {
  group('SeriesScheduleService.parseHtml', () {
    test(
      'extracts day, series title, episode and poster from a day column',
      () {
        const html = '''
        <main>
          <section class="day-column" data-day="السبت">
            <h2>26 ديسمبر يوم العرض السبت</h2>
            <article class="schedule-item">
              <a href="/series/blue-night/">
                <img data-src="/images/blue-night.jpg" alt="ليلة زرقاء" />
                <span>ليلة زرقاء</span>
              </a>
              <span class="episode">الحلقة 14</span>
            </article>
          </section>
        </main>
      ''';

        final entries = SeriesScheduleService.parseHtml(
          html,
          baseUri: Uri.parse('https://d7.shooflive.cfd/series-schedule/'),
        );

        expect(entries, hasLength(1));
        expect(entries.single.weekday, DateTime.saturday);
        expect(entries.single.title, 'ليلة زرقاء');
        expect(entries.single.episode, 'الحلقة 14');
        expect(
          entries.single.seriesUrl,
          'https://d7.shooflive.cfd/series/blue-night/',
        );
        expect(
          entries.single.posterUrl,
          'https://d7.shooflive.cfd/images/blue-night.jpg',
        );
      },
    );

    test('parses current ShoofLive sk-col schedule markup', () {
      const html = '''
        <section class="sk-col" id="day-2" data-day
          aria-label="الثلاثاء 29 ديسمبر">
          <header>الثلاثاء 9 مسلسلات 29 ديسمبر</header>
          <article class="hc">
            <a href="/series/current-schedule-series/">
              <img data-src="/images/current-schedule.webp" alt="مسلسل شوف">
              <span class="sl-tx">مسلسل شوف</span>
            </a>
            <span>الحلقة 7</span>
          </article>
        </section>
      ''';

      final entries = SeriesScheduleService.parseHtml(
        html,
        baseUri: Uri.parse('https://ds1.shooflive.cfd/series-schedule/'),
      );

      expect(entries, hasLength(1));
      expect(entries.single.weekday, DateTime.tuesday);
      expect(entries.single.episode, 'الحلقة 7');
      expect(
        entries.single.seriesUrl,
        'https://ds1.shooflive.cfd/series/current-schedule-series/',
      );
    });

    test('deduplicates image and title links for the same airing', () {
      const html = '''
        <section class="schedule-day" data-weekday="monday">
          <article class="schedule-item">
            <a href="/series/one/"><img src="/one.jpg" alt="المسلسل الأول" /></a>
            <a href="/series/one/">المسلسل الأول</a>
            <span>الحلقة ٨</span>
          </article>
        </section>
      ''';

      final entries = SeriesScheduleService.parseHtml(html);

      expect(entries, hasLength(1));
      expect(entries.single.weekday, DateTime.monday);
      expect(entries.single.title, 'المسلسل الأول');
      expect(entries.single.episode, 'الحلقة ٨');
    });

    test('deduplicates alternate links for one series on the same day', () {
      const html = '''
        <section class="schedule-day" data-weekday="saturday">
          <article class="schedule-item">
            <a href="/series/esref-tek/"><img src="" alt="مسلسلات تركية مسلسل أشرف تيك" /></a>
            <span>مسلسلات تركية مسلسل أشرف تيك</span>
          </article>
          <article class="schedule-item">
            <a href="/series/esref-tek/?ref=calendar"><img src="/esref.jpg" alt="مسلسل أشرف تيك" /></a>
            <span>الحلقة 12</span>
          </article>
        </section>
      ''';

      final entries = SeriesScheduleService.parseHtml(html);

      expect(entries, hasLength(1));
      expect(entries.single.title, 'أشرف تيك');
      expect(entries.single.posterUrl, contains('/esref.jpg'));
      expect(entries.single.weekday, DateTime.saturday);
    });

    test('removes singular and plural series labels from displayed titles', () {
      const html = '''
        <section class="schedule-day" data-weekday="saturday">
          <article class="schedule-item">
            <a href="/series/esref-tek/">
              <img src="/esref.jpg" alt="مسلسلات أشرف تيك" />
            </a>
            <span>الحلقة 12</span>
          </article>
        </section>
      ''';

      final entries = SeriesScheduleService.parseHtml(html);

      expect(entries, hasLength(1));
      expect(entries.single.title, 'أشرف تيك');
      expect(
        SeriesScheduleService.cleanSeriesTitle('أشرف تيك مسلسل'),
        'أشرف تيك',
      );
      expect(
        SeriesScheduleService.cleanSeriesTitle('أشرف تيك مسلسلات'),
        'أشرف تيك',
      );
      expect(
        SeriesScheduleService.cleanSeriesTitle('أشرف تيك مسلسلات تركية'),
        'أشرف تيك',
      );
    });

    test('ignores links outside recognized day groups', () {
      final entries = SeriesScheduleService.parseHtml(
        '<a href="/series/unknown/">عنوان بلا يوم</a>',
      );
      expect(entries, isEmpty);
    });
    test('rejects untrusted series and poster URLs in schedule markup', () {
      const html = '''
        <section class="schedule-day" data-weekday="monday">
          <article class="schedule-item">
            <a href="https://outside.example/series/remote/" title="مسلسل خارجي">
              <img src="https://outside.example/poster.webp">
            </a>
          </article>
          <article class="schedule-item">
            <a href="/series/local/" title="مسلسل محلي">
              <img src="http://127.0.0.1/private.webp">
            </a>
          </article>
        </section>
      ''';

      final entries = SeriesScheduleService.parseHtml(
        html,
        baseUri: Uri.parse('https://ds1.shooflive.cfd/series-schedule/'),
      );

      expect(entries, hasLength(1));
      expect(entries.single.title, 'محلي');
      expect(entries.single.posterUrl, isEmpty);
    });

    test('reminder identity is stable across ShoofLive origins', () {
      final fromOldOrigin = SeriesScheduleEntry.create(
        title: 'مسلسل أشرف تيك',
        episode: 'الحلقة 5',
        posterUrl: '',
        seriesUrl: 'https://d7.shooflive.cfd/series/esref-tek/',
        weekday: DateTime.monday,
      );
      final fromNewOrigin = SeriesScheduleEntry.create(
        title: 'مسلسل أشرف تيك',
        episode: 'الحلقة 5',
        posterUrl: '',
        seriesUrl: 'https://ds1.shooflive.cfd/series/esref-tek?ref=schedule',
        weekday: DateTime.monday,
      );

      expect(fromOldOrigin.id, fromNewOrigin.id);
    });

    test('normalizes Arabic title prefixes for airing comparisons', () {
      expect(
        SeriesScheduleService.normalizedSeriesTitle(
          'مسلسلات تركية مسلسل أَشْرَف تيك',
        ),
        SeriesScheduleService.normalizedSeriesTitle('اشرف تيك مسلسل'),
      );
    });
  });

  group('SeriesScheduleService cache', () {
    setUp(() => ApiCache.instance.invalidatePrefix('schedule|weekly-v1'));
    tearDown(() => ApiCache.instance.invalidatePrefix('schedule|weekly-v1'));

    test('schedule uses the verified shared ShoofLive worker origin', () async {
      SharedPreferences.setMockInitialValues({});
      final requested = <Uri>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requested.add(request.uri);
            if (request.uri.host == 'shooflive.watch') {
              handler.resolve(
                Response<String>(
                  requestOptions: request,
                  statusCode: 302,
                  headers: Headers.fromMap({
                    'location': ['https://ds1.shooflive.cfd/turkish-series/'],
                  }),
                ),
              );
              return;
            }
            final body = request.uri.path == '/series-schedule/'
                ? '''
                    <section class="sk-col" data-day aria-label="الثلاثاء">
                      <header>الثلاثاء</header>
                      <article class="hc">
                        <a href="/series/current/">
                          <img src="/poster.webp" alt="مسلسل حالي">
                          مسلسل حالي
                        </a>
                        <span>الحلقة 4</span>
                      </article>
                    </section>
                  '''
                : '<html><head><title>ShoofLive</title></head></html>';
            handler.resolve(
              Response<String>(
                requestOptions: request,
                statusCode: 200,
                data: body,
              ),
            );
          },
        ),
      );
      final service = SeriesScheduleService(
        shoofliveService: ShoofliveService(dio: dio),
      );

      final entries = await service.fetchWeeklySchedule();

      expect(
        requested.any(
          (uri) =>
              uri.host == 'ds1.shooflive.cfd' &&
              uri.path == '/series-schedule/',
        ),
        isTrue,
      );
      expect(entries, hasLength(1));
      expect(entries.single.weekday, DateTime.tuesday);
      expect(
        entries.single.seriesUrl,
        'https://ds1.shooflive.cfd/series/current/',
      );
    });

    test(
      'unrecognized schedule markup is an error and is not cached',
      () async {
        SharedPreferences.setMockInitialValues({});
        var scheduleRequests = 0;
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              if (request.uri.path == '/series-schedule/') scheduleRequests++;
              handler.resolve(
                Response<String>(
                  requestOptions: request,
                  statusCode: 200,
                  data: '<html><body>Changed schedule layout</body></html>',
                ),
              );
            },
          ),
        );
        final service = SeriesScheduleService(
          shoofliveService: ShoofliveService(dio: dio),
        );

        await expectLater(service.fetchWeeklySchedule(), throwsStateError);
        await expectLater(service.fetchWeeklySchedule(), throwsStateError);

        expect(scheduleRequests, 2);
      },
    );

    test('recognized empty schedule is still a valid empty result', () async {
      SharedPreferences.setMockInitialValues({});
      var scheduleRequests = 0;
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            if (request.uri.path == '/series-schedule/') scheduleRequests++;
            handler.resolve(
              Response<String>(
                requestOptions: request,
                statusCode: 200,
                data: '''
                  <section class="sk-col" data-day aria-label="الاثنين">
                    <p>لا توجد حلقات اليوم</p>
                  </section>
                ''',
              ),
            );
          },
        ),
      );
      final service = SeriesScheduleService(
        shoofliveService: ShoofliveService(dio: dio),
      );

      expect(await service.fetchWeeklySchedule(), isEmpty);
      expect(await service.fetchWeeklySchedule(), isEmpty);
      expect(scheduleRequests, 1);
    });

    test('preload is reused and explicit refresh fetches again', () async {
      var calls = 0;
      final entry = SeriesScheduleEntry.create(
        title: 'مسلسل تجريبي',
        episode: 'الحلقة 8',
        posterUrl: 'https://example.test/poster.jpg',
        seriesUrl: 'https://example.test/series/demo',
        weekday: DateTime.monday,
      );
      final service = SeriesScheduleService(
        scheduleLoader: () async {
          calls++;
          return [entry];
        },
      );

      await service.prefetchWeeklySchedule();
      expect(await service.fetchWeeklySchedule(), [entry]);
      expect(calls, 1);

      await service.fetchWeeklySchedule(forceRefresh: true);
      expect(calls, 2);
    });
  });
}
