import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/shooflive_service.dart';
import 'package:fasel_plus/services/shooflive_packed_stream_extractor.dart';
import 'package:fasel_plus/features/player/shooflive_player_page.dart';

void main() {
  const base = 'https://s1.shooflive.cyou';

  group('Shooflive catalogue transport', () {
    test('follows only verified canonical worker and loads legacy cards', () async {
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
                    'location': ['https://d2.shooflive.cfd${request.uri.path}'],
                  }),
                ),
              );
            } else {
              handler.resolve(
                Response<String>(
                  requestOptions: request,
                  statusCode: 200,
                  data: request.uri.path.contains('/series/')
                      ? '<main><div class="info"><h1>مسلسل مترجم</h1></div></main>'
                      : '<article class="postEp"><a href="/series/active/" '
                            'title="مسلسل مترجم"><img data-src="/poster.webp"></a></article>',
                ),
              );
            }
          },
        ),
      );
      final service = ShoofliveService(dio: dio);
      final cards = await service.fetchTurkishSeries();
      expect(
        cards.single.contentUrl,
        'https://d2.shooflive.cfd/series/active/',
      );
      expect(cards.single.imageUrl, 'https://d2.shooflive.cfd/poster.webp');
      final details = await service.fetchSeriesDetails(
        'https://s1.shooflive.cyou/series/legacy/',
      );
      expect(details?.title, 'مسلسل مترجم');
      expect(requested.map((uri) => uri.host), [
        'shooflive.watch', // Startup destination check.
        'd2.shooflive.cfd',
        'd2.shooflive.cfd', // Catalogue and legacy-card requests reuse it.
      ]);
    });

    test('follows the reported iPhone m4 Shooflive redirect', () async {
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
                    'location': [
                      'https://m4.shooflive.buzz${request.uri.path}',
                    ],
                  }),
                ),
              );
            } else {
              handler.resolve(
                Response<String>(
                  requestOptions: request,
                  statusCode: 200,
                  data:
                      '<article class="postEp"><a href="/series/active/" '
                      'title="مسلسل مترجم"><img src="/poster.webp"></a></article>',
                ),
              );
            }
          },
        ),
      );

      final cards = await ShoofliveService(dio: dio).fetchTurkishSeries();

      expect(requested.map((uri) => uri.host), [
        'shooflive.watch',
        'm4.shooflive.buzz',
      ]);
      expect(
        cards.single.contentUrl,
        'https://m4.shooflive.buzz/series/active/',
      );
      expect(cards.single.imageUrl, 'https://m4.shooflive.buzz/poster.webp');
    });

    test(
      'follows rotating p1 worker redirect and its canonical path hop',
      () async {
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
                      'location': ['https://p1.shooflive.cfd//turkish-series/'],
                    }),
                  ),
                );
              } else if (request.uri.path == '//turkish-series/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 301,
                    headers: Headers.fromMap({
                      'location': [
                        'https://p1.shooflive.cfd/turkish-series/?worker=1',
                      ],
                    }),
                  ),
                );
              } else {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 200,
                    data:
                        '<article class="postEp"><a href="/series/active/" '
                        'title="مسلسل مترجم"><img src="/poster.webp"></a></article>',
                  ),
                );
              }
            },
          ),
        );

        final cards = await ShoofliveService(dio: dio).fetchTurkishSeries();

        expect(requested.map((uri) => uri.host), [
          'shooflive.watch',
          'p1.shooflive.cfd',
          'p1.shooflive.cfd',
        ]);
        expect(
          cards.single.contentUrl,
          'https://p1.shooflive.cfd/series/active/',
        );
      },
    );

    test(
      'follows arbitrary HTTPS redirects without globally trusting the host',
      () async {
        final requestedHosts = <String>[];
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              requestedHosts.add(request.uri.host);
              if (request.uri.host == 'shooflive.watch') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 302,
                    headers: Headers.fromMap({
                      'location': [
                        'https://redirected.example/turkish-series/',
                      ],
                    }),
                  ),
                );
              } else {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 200,
                    data:
                        '<article class="postEp"><a href="/series/active/" '
                        'title="مسلسل مترجم"><img src="/poster.webp"></a></article>',
                  ),
                );
              }
            },
          ),
        );

        final cards = await ShoofliveService(dio: dio).fetchTurkishSeries();

        expect(requestedHosts, ['shooflive.watch', 'redirected.example']);
        expect(
          cards.single.contentUrl,
          'https://shooflive.watch/series/active/',
        );
        expect(
          ShoofliveService.isShoofliveUrl(
            Uri.parse('https://redirected.example/episode/example/'),
          ),
          isFalse,
        );
      },
    );

    test('rejects insecure redirect destinations', () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) => handler.resolve(
            Response<String>(
              requestOptions: request,
              statusCode: 302,
              headers: Headers.fromMap({
                'location': ['http://unsafe.example/turkish-series/'],
              }),
            ),
          ),
        ),
      );
      await expectLater(
        ShoofliveService(dio: dio).fetchTurkishSeries(),
        throwsStateError,
      );
    });

    test(
      'falls back to browser HTML only on a native connection failure',
      () async {
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.connectionError,
                ),
              );
            },
          ),
        );
        final seen = <Uri>[];
        final service = ShoofliveService(
          dio: dio,
          browserLoader: (uri) async {
            seen.add(uri);
            final landed = uri.path == '/turkish-series/'
                ? Uri.parse('https://m4.shooflive.buzz/turkish-series/')
                : uri;
            if (uri.path == '/turkish-series/') {
              return (
                body:
                    '<article class="postEp"><a href="/series/active/" '
                    'title="مسلسل أشرف تيك"><img src="/poster.webp"></a></article>',
                uri: landed,
              );
            }
            return (
              body:
                  '<main><div class="info"><h1>مسلسل أشرف تيك</h1>'
                  '<div class="story">قصة مترجمة</div></div>'
                  '<a href="/episode/one/" title="الحلقة 1 مترجمة">'
                  'الحلقة 1 مترجمة</a></main>',
              uri: landed,
            );
          },
        );
        final cards = await service.fetchTurkishSeries();
        expect(cards, hasLength(1));
        final details = await service.fetchSeriesDetails(
          cards.single.contentUrl,
        );
        expect(details?.episodes, hasLength(1));
        expect(seen.map((uri) => uri.path), [
          '/turkish-series/',
          '/series/active/',
        ]);
      },
    );

    test(
      'resolves relative links from the browser final redirect URL',
      () async {
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) => handler.reject(
              DioException(
                requestOptions: request,
                type: DioExceptionType.connectionError,
              ),
            ),
          ),
        );
        final finalUrl = Uri.parse('https://m4.shooflive.buzz/series/final/');
        final service = ShoofliveService(
          dio: dio,
          browserLoader: (_) async => (
            body:
                '<main><div class="info"><h1>مسلسل مترجم</h1></div>'
                '<a href="episode/ep-1/" title="الحلقة 1 مترجمة">'
                'الحلقة 1 مترجمة</a></main>',
            uri: finalUrl,
          ),
        );

        final details = await service.fetchSeriesDetails(
          'https://d2.shooflive.cfd/series/original/',
        );

        expect(
          details?.episodes.single.watchUrl,
          'https://m4.shooflive.buzz/series/final/episode/ep-1/servers/',
        );
      },
    );

    test('does not use browser fallback for HTTP errors', () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            handler.reject(
              DioException(
                requestOptions: request,
                type: DioExceptionType.badResponse,
                response: Response(requestOptions: request, statusCode: 403),
              ),
            );
          },
        ),
      );
      var usedBrowser = false;
      final service = ShoofliveService(
        dio: dio,
        browserLoader: (_) async {
          usedBrowser = true;
          return (
            body: '<html></html>',
            uri: Uri.parse('https://shooflive.watch/turkish-series/'),
          );
        },
      );
      await expectLater(
        service.fetchTurkishSeries(),
        throwsA(isA<DioException>()),
      );
      expect(usedBrowser, isFalse);
    });

    test(
      'startup destination check replaces a changed persisted origin',
      () async {
        SharedPreferences.setMockInitialValues({
          'shooflive_resolved_origin': 'https://d2.shooflive.cfd',
        });
        final requestedHosts = <String>[];
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              requestedHosts.add(request.uri.host);
              if (request.uri.host == 'shooflive.watch') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 302,
                    headers: Headers.fromMap({
                      'location': ['https://m4.shooflive.buzz/turkish-series/'],
                    }),
                  ),
                );
              } else {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 200,
                    data: '<html><head><title>Catalogue</title></head></html>',
                  ),
                );
              }
            },
          ),
        );

        final service = ShoofliveService(dio: dio);
        await service.initializeSourceOrigin();
        await service.fetchSeriesDetails(
          'https://d2.shooflive.cfd/series/old-worker/',
        );

        expect(service.baseUrl, 'https://m4.shooflive.buzz');
        expect(requestedHosts, [
          'shooflive.watch',
          'm4.shooflive.buzz',
          'm4.shooflive.buzz',
        ]);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('shooflive_resolved_origin'), service.baseUrl);
      },
    );

    test(
      'startup destination check retains an unchanged persisted origin',
      () async {
        SharedPreferences.setMockInitialValues({
          'shooflive_resolved_origin': 'https://d2.shooflive.cfd',
        });
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              handler.resolve(
                Response<String>(
                  requestOptions: request,
                  statusCode: request.uri.host == 'shooflive.watch' ? 302 : 200,
                  headers: request.uri.host == 'shooflive.watch'
                      ? Headers.fromMap({
                          'location': [
                            'https://d2.shooflive.cfd/turkish-series/',
                          ],
                        })
                      : Headers(),
                  data: '<html><head><title>Catalogue</title></head></html>',
                ),
              );
            },
          ),
        );

        final service = ShoofliveService(dio: dio);
        await service.initializeSourceOrigin();

        expect(service.baseUrl, 'https://d2.shooflive.cfd');
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('shooflive_resolved_origin'), service.baseUrl);
      },
    );
  });

  group('Shooflive non-foreign archive transport', () {
    test('requests category pagination and tags returned series', () async {
      SharedPreferences.setMockInitialValues({});
      final requested = <Uri>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requested.add(request.uri);
            handler.resolve(
              Response<String>(
                requestOptions: request,
                statusCode: 200,
                data: '''
                  <article class="postEp">
                    <a href="/series/arabic/" title="مسلسل عربي">
                      <img src="/posters/arabic.webp">
                    </a>
                  </article>
                ''',
              ),
            );
          },
        ),
      );

      final cards = await ShoofliveService(
        dio: dio,
      ).fetchSeriesCategory(ShoofliveSeriesCategory.arabic, page: 2);

      expect(requested.map((uri) => uri.path), [
        '/turkish-series/', // Redirect-origin verification.
        '/arabic-series/page/2/',
      ]);
      expect(
        cards.single.contentUrl,
        '${ShoofliveService.canonicalBaseUrl}/series/arabic/',
      );
      expect(cards.single.sourceCategory, 'arabic-series');
      expect(cards.single.source, ContentSource.shooflive);
    });
  });

  group('Shooflive search', () {
    test(
      'parses the server-rendered result cards and rejects unsafe entries',
      () {
        final results = ShoofliveService.parseSearchPage('''
        <section class="slv2-grid">
          <a class="slv2-card" href="/series/honey/" title="مسلسل Honey">
            <img data-src="/posters/honey.webp">
            <div class="slv2-name">مسلسل Honey</div>
          </a>
          <a class="slv2-card" href="/series/honey/?ref=duplicate">
            <div class="slv2-name">مسلسل Honey (نسخة مكررة)</div>
          </a>
          <a class="slv2-card" href="/series/dubbed/" title="مسلسل مدبلج">
            <div class="slv2-name">مسلسل مدبلج</div>
          </a>
          <a class="slv2-card" href="/movie/example/" title="فيلم">
            <div class="slv2-name">فيلم</div>
          </a>
          <a class="slv2-card" href="https://outside.example/series/unsafe/">
            <div class="slv2-name">رابط خارجي</div>
          </a>
        </section>
        ''', pageUri: Uri.parse('https://d7.shooflive.cfd/?s=Honey'));

        expect(results, hasLength(1));
        expect(results.single.title, 'مسلسل Honey');
        expect(results.single.source, ContentSource.shooflive);
        expect(results.single.dataType, 'series');
        expect(
          results.single.contentUrl,
          'https://d7.shooflive.cfd/series/honey/',
        );
        expect(
          results.single.imageUrl,
          'https://d7.shooflive.cfd/posters/honey.webp',
        );
      },
    );

    test(
      'requests the encoded public search parameter and does not invent pages',
      () async {
        SharedPreferences.setMockInitialValues({});
        final requested = <Uri>[];
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              requested.add(request.uri);
              handler.resolve(
                Response<String>(
                  requestOptions: request,
                  statusCode: 200,
                  data: request.uri.queryParameters.containsKey('s')
                      ? '''<section class="slv2-grid">
                         <a class="slv2-card" href="/series/the-pitt/"
                           title="مسلسل The Pitt">
                           <img src="/posters/the-pitt.webp">
                           <div class="slv2-name">مسلسل The Pitt</div>
                         </a>
                       </section>'''
                      : '<html><head><title>Catalogue</title></head></html>',
                ),
              );
            },
          ),
        );

        final service = ShoofliveService(dio: dio);
        final results = await service.search('The Pitt');
        final noNextPage = await service.search('The Pitt', page: 2);

        expect(results, hasLength(1));
        expect(results.single.source, ContentSource.shooflive);
        expect(requested.last.queryParameters, {'s': 'The Pitt'});
        expect(
          requested.where((uri) => uri.queryParameters.containsKey('s')),
          hasLength(1),
        );
        expect(noNextPage, isEmpty);
      },
    );
  });

  group('Shooflive catalogue parser', () {
    test('parses a non-foreign category page with category metadata', () {
      final movies = ShoofliveService.parseSeriesCategoryPage(
        '''
        <main>
          <article class="postEp">
            <a href="/series/arabic/" title="مسلسل عربي أصلي">
              <img data-src="/posters/arabic.webp">
            </a>
          </article>
          <article class="postEp">
            <a href="/series/dubbed/" title="مسلسل مدبلج">
              <img src="/posters/dubbed.webp">
            </a>
          </article>
          <article class="postEp">
            <a href="/series/dubbed/?ref=duplicate">نسخة مكررة</a>
          </article>
          <article class="postEp">
            <a href="/movies/not-a-series/">فيلم</a>
          </article>
          <article class="postEp">
            <a href="https://outside.example/series/foreign/">رابط خارجي</a>
          </article>
        </main>
        ''',
        pageUri: Uri.parse('$base/arabic-series/'),
        category: ShoofliveSeriesCategory.arabic,
      );

      expect(movies, hasLength(2));
      expect(movies.map((movie) => movie.title), [
        'مسلسل عربي أصلي',
        'مسلسل مدبلج',
      ]);
      expect(
        movies.every((movie) => movie.source == ContentSource.shooflive),
        isTrue,
      );
      expect(
        movies.every((movie) => movie.sourceCategory == 'arabic-series'),
        isTrue,
      );
      expect(movies.first.imageUrl, '$base/posters/arabic.webp');
      expect(
        ShoofliveSeriesCategory.values.map((category) => category.slug),
        isNot(contains('foreign-series')),
      );
    });

    test('parses current short-series card markup and lazy posters', () {
      final movies = ShoofliveService.parseSeriesCategoryPage(
        '''
        <section class="slv2-grid">
          <a class="slv2-card" href="/series/after-divorce/"
            title="مسلسل عاد يطاردني بعد الطلاق مترجم">
            <img data-src="/posters/after-divorce.webp">
            <div class="slv2-name">مسلسل عاد يطاردني بعد الطلاق مترجم</div>
          </a>
          <a class="slv2-card" href="/series/after-divorce/?duplicate=1">
            <div class="slv2-name">نسخة مكررة</div>
          </a>
          <a class="slv2-card" href="/episode/not-a-series/">
            <div class="slv2-name">حلقة غير مؤهلة</div>
          </a>
          <a class="slv2-card" href="https://outside.example/series/unsafe/">
            <div class="slv2-name">رابط خارجي</div>
          </a>
        </section>
        ''',
        pageUri: Uri.parse('$base/short-series/'),
        category: ShoofliveSeriesCategory.short,
      );

      expect(movies, hasLength(1));
      expect(movies.single.title, 'مسلسل عاد يطاردني بعد الطلاق مترجم');
      expect(movies.single.contentUrl, '$base/series/after-divorce/');
      expect(movies.single.imageUrl, '$base/posters/after-divorce.webp');
      expect(movies.single.sourceCategory, 'short-series');
      expect(movies.single.source, ContentSource.shooflive);
    });

    test('parses short-series posts that use movie permalinks', () {
      const page = '''
        <main>
          <article class="post">
            <div class="block-post">
              <a href="/movies/short-translated/"
                title="مسلسل قصير مترجم">
                <div class="posterThumb"><img class="imgBg"
                  src="/posters/short-translated.webp"></div>
                <div class="title">مسلسل قصير مترجم</div>
              </a>
            </div>
          </article>
          <article class="post">
            <div class="block-post">
              <a href="/movies/short-dubbed/"
                title="مسلسل قصير مدبلج">
                <div class="posterThumb"><img class="imgBg"
                  src="/posters/short-dubbed.webp"></div>
                <div class="title">مسلسل قصير مدبلج</div>
              </a>
            </div>
          </article>
        </main>
      ''';
      final pageUri = Uri.parse('$base/short-series/');

      final shortSeries = ShoofliveService.parseSeriesCategoryPage(
        page,
        pageUri: pageUri,
        category: ShoofliveSeriesCategory.short,
      );
      final arabicSeries = ShoofliveService.parseSeriesCategoryPage(
        page,
        pageUri: pageUri,
        category: ShoofliveSeriesCategory.arabic,
      );

      expect(shortSeries, hasLength(2));
      expect(shortSeries.first.contentUrl, '$base/movies/short-translated/');
      expect(shortSeries.first.imageUrl, '$base/posters/short-translated.webp');
      expect(shortSeries.every((movie) => movie.dataType == 'series'), isTrue);
      expect(
        shortSeries.every((movie) => movie.sourceCategory == 'short-series'),
        isTrue,
      );
      expect(arabicSeries, isEmpty);
    });

    test(
      'selects the immediate Shooflive episode even when rows are newest-first',
      () {
        final episodes = [
          Episode(
            title: 'الحلقة 3 مترجمة',
            watchUrl: 'https://shooflive.watch/episode/sea-ep-3/servers/',
            source: ContentSource.shooflive,
          ),
          Episode(
            title: 'الحلقة 2 مترجمة',
            watchUrl: 'https://shooflive.watch/episode/sea-ep-2/servers/',
            source: ContentSource.shooflive,
          ),
        ];

        expect(
          ShoofliveService.nextEpisodeAfter(episodes, 1)?.watchUrl,
          'https://shooflive.watch/episode/sea-ep-2/servers/',
        );
        expect(
          ShoofliveService.nextEpisodeAfter(episodes, 3),
          isNull,
          reason:
              'Do not substitute an out-of-order row for the exact successor',
        );
      },
    );

    test('keeps category series and excludes cards marked dubbed', () {
      final movies = ShoofliveService.parseTurkishSeriesPage('''
        <main>
          <article class="postEp">
            <a href="/series/sea/" title="مسلسل هذا البحر سوف يفيض">
              <div class="poster"><img data-src="/posters/sea.webp"></div>
            </a>
          </article>
          <section class="slv2-grid">
            <a class="slv2-card" href="/series/sea-dub/">
              <img src="/posters/dub.webp">
              <div class="slv2-name">مسلسل هذا البحر مدبلج</div>
            </a>
          </section>
          <article class="postEp">
            <a href="/title/legacy/">غير مسلسل</a>
          </article>
        </main>
        ''', pageUri: Uri.parse('$base/turkish-series/'));

      expect(movies, hasLength(1));
      expect(movies.single.source, ContentSource.shooflive);
      expect(movies.single.title, 'مسلسل هذا البحر سوف يفيض');
      expect(movies.single.contentUrl, '$base/series/sea/');
      expect(movies.single.imageUrl, '$base/posters/sea.webp');
    });

    test('parses translated episodes only and builds server page URLs', () {
      final details = ShoofliveService.parseSeriesDetails('''
        <main>
          <div class="info">
            <h1>مسلسل هذا البحر سوف يفيض</h1>
            <div class="story">قصة مسلسل تركي.</div>
          </div>
          <div class="poster"><img src="/posters/sea.webp"></div>
          <article><a href="/episode/sea-43/" title="الحلقة 43 مترجمة">
            <img src="/posters/43.webp">الحلقة 43 مترجمة
          </a></article>
          <article><a href="/episode/sea-42/" title="الحلقة 42 مترجمة">
            الحلقة 42 مترجمة
          </a></article>
          <article><a href="/episode/sea-dub/" title="الحلقة 1 مدبلجة">
            الحلقة 1 مدبلجة
          </a></article>
          <article><a href="/episode/sea-44/" title="الحلقة 44 مترجمة">
            سيتم إضافة الحلقة فور نزولها
          </a></article>
        </main>
        ''', pageUri: Uri.parse('$base/series/sea/'));

      expect(details, isNotNull);
      expect(details!.source, ContentSource.shooflive);
      expect(details.title, 'مسلسل هذا البحر سوف يفيض');
      expect(details.description, 'قصة مسلسل تركي.');
      expect(details.isSeries, isTrue);
      expect(details.seasons, isEmpty);
      expect(details.episodes, hasLength(2));
      expect(details.episodes.first.source, ContentSource.shooflive);
      expect(details.episodes.first.watchUrl, '$base/episode/sea-43/servers/');
      expect(details.episodes.first.title, 'الحلقة 43 مترجمة');
      expect(details.episodes.first.episodeNumber, 43);
      expect(details.episodes.first.imageUrl, '$base/posters/43.webp');
      expect(details.episodes.last.watchUrl, '$base/episode/sea-42/servers/');
    });

    test('non-Turkish categories retain local and dubbed episode labels', () {
      const detailPage = '''
        <main>
          <div class="info"><h1>مسلسل عربي</h1></div>
          <article><a href="/episode/arabic-2/" title="الحلقة 2">
            الحلقة 2
          </a></article>
          <article><a href="/episode/dubbed-1/" title="الحلقة 1 مدبلجة">
            الحلقة 1 مدبلجة
          </a></article>
          <article><a href="/episode/subtitled-1/" title="الحلقة 1 مترجمة">
            الحلقة 1 مترجمة
          </a></article>
        </main>
      ''';
      final arabicDetails = ShoofliveService.parseSeriesDetails(
        detailPage,
        pageUri: Uri.parse('$base/series/arabic/'),
        requireTranslatedEpisodes: false,
      );
      final turkishDetails = ShoofliveService.parseSeriesDetails(
        detailPage,
        pageUri: Uri.parse('$base/series/arabic/'),
      );

      expect(arabicDetails?.episodes, hasLength(3));
      expect(
        arabicDetails!.episodes.map((episode) => episode.watchUrl),
        contains('$base/episode/arabic-2/servers/'),
      );
      expect(
        arabicDetails.episodes.map((episode) => episode.watchUrl),
        contains('$base/episode/dubbed-1/servers/'),
      );
      expect(turkishDetails?.episodes, hasLength(1));
      expect(
        turkishDetails!.episodes.single.watchUrl,
        '$base/episode/subtitled-1/servers/',
      );
    });

    test('dubbed series use dubbed episode labels consistently', () {
      final details = ShoofliveService.parseSeriesDetails(
        '''
        <main><div class="info"><h1>مسلسل أشرف تيك مدبلج</h1></div>
          <article><a href="/episode/esref-2/" title="الحلقة 2 مترجمة">
            الحلقة 2 مترجمة
          </a></article>
        </main>
        ''',
        pageUri: Uri.parse('$base/series/esref-tek/'),
        requireTranslatedEpisodes: false,
      );

      expect(details?.episodes.single.title, 'الحلقة 2 مدبلجة');
      expect(
        ShoofliveService.cleanEpisodeTitle(
          'Episode 3',
          seriesTitle: 'مسلسل أشرف تيك مدبلج',
        ),
        'الحلقة 3 مدبلجة',
      );
    });

    test('extracts the embedded player instead of the Shooflive site page', () {
      final servers = ShoofliveService.parsePlaybackServers('''
        <div class="getEmbed"><div class="watch">
          <iframe title="Voe" src="https://shooof.online/play/asi.S01E05"></iframe>
          <iframe data-server="CDN" data-src="https://cdn.example/player?id=12"></iframe>
          <iframe src="http://insecure.example/player"></iframe>
        </div></div>
        ''', pageUri: Uri.parse('$base/episode/sample/'));

      expect(servers, hasLength(2));
      expect(servers.first.name, 'Voe');
      expect(servers.first.url, 'https://shooof.online/play/asi.S01E05');
      expect(servers.last.name, 'CDN');
      expect(servers.last.url, 'https://cdn.example/player?id=12');
      expect(
        ShoofliveService.cleanEpisodeTitle(
          'مسلسل صيف جاف الحلقة مترجمة 3',
          seriesTitle: 'مسلسل صيف جاف',
        ),
        'الحلقة 3 مترجمة',
      );
      expect(ShoofliveService.episodeNumberFrom('الحلقة 3 مترجمة'), 3);
      expect(ShoofliveService.episodeNumberFrom('Esref-Tek-S01E01'), 1);
      expect(ShoofliveService.seasonNumberFrom('Season 2 Episode 3'), 2);
      expect(ShoofliveService.seasonNumberFrom('S01E01'), 1);
    });

    test('resolves the supported provider to its direct signed stream', () async {
      final requested = <Uri>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requested.add(options.uri);
            final host = options.uri.host;
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: host == 'cdnplus.org' ? 302 : 200,
                headers: host == 'cdnplus.org'
                    ? Headers.fromMap({
                        'location': ['https://cdnplus.buzz/embed-1.html'],
                      })
                    : null,
                data: switch (host) {
                  'shooflive.watch' =>
                    '<div class="getEmbed"><div class="watch">'
                        '<iframe src="https://shooof.online/play/esref-s01e01"></iframe>'
                        '</div></div>',
                  'shooof.online' =>
                    '<script id="sp-data" type="application/json">'
                        '{"servers":[{"name":"CDNPLUS","type":"iframe",'
                        '"src":"https://cdnplus.org/embed-1.html"}]}</script>',
                  'media.example' =>
                    '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1500000,RESOLUTION=1280x720\nvideo/720.m3u8\n'
                        '#EXT-X-STREAM-INF:BANDWIDTH=700000,RESOLUTION=854x480\nvideo/480.m3u8\n',
                  _ =>
                    'file: "https://media.example/master.m3u8?token=a%2Fb&exp=99";',
                },
              ),
            );
          },
        ),
      );

      final streams = await ShoofliveService(
        dio: dio,
      ).fetchPlaybackServers('https://shooflive.watch/episode/test-1/servers/');

      expect(requested.map((uri) => uri.host), [
        'shooflive.watch', // Startup destination check.
        'shooflive.watch', // Episode-page fetch.
        'shooof.online',
        'cdnplus.org',
        'cdnplus.buzz',
        'media.example',
      ]);
      expect(streams, hasLength(1));
      expect(
        streams.single.url,
        'https://media.example/master.m3u8?token=a%2Fb&exp=99',
      );
      expect(
        streams.single.headers['Referer'],
        'https://cdnplus.buzz/embed-1.html',
      );
      expect(streams.single.qualities, {
        '720p': 'https://media.example/video/720.m3u8?token=a%2Fb&exp=99',
        '480p': 'https://media.example/video/480.m3u8?token=a%2Fb&exp=99',
      });
    });

    test('resolves providers concurrently without downloading segments', () async {
      final blocked = Completer<void>();
      final secondArrived = Completer<void>();
      final firstPlayable = Completer<List<ShoofliveServer>>();
      final snapshots = <List<ShoofliveServer>>[];
      final requested = <String>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            final path = options.uri.path;
            requested.add(path);
            if (options.uri.host == 'slow.example') await blocked.future;
            if (options.uri.host == 'fast.example') secondArrived.complete();
            final body = switch (options.uri.host) {
              'shooflive.watch' =>
                '<iframe src="https://shooof.online/play/episode"></iframe>',
              'shooof.online' =>
                '<script id="sp-data" type="application/json">'
                    '{"servers":[{"name":"Slow","src":"https://slow.example/embed"},'
                    '{"name":"Fast","src":"https://fast.example/embed"}]}</script>',
              'slow.example' => 'file: "https://media.example/slow.m3u8";',
              'fast.example' => 'file: "https://media.example/fast.mp4";',
              _ => '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1280x720\n720.m3u8\n',
            };
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: body,
              ),
            );
          },
        ),
      );
      final resolution = ShoofliveService(dio: dio).fetchPlaybackServers(
        'https://shooflive.watch/episode/test/servers/',
        onProgress: (servers) {
          snapshots.add(servers);
          if (!firstPlayable.isCompleted) firstPlayable.complete(servers);
        },
      );
      await secondArrived.future.timeout(const Duration(seconds: 2));
      final early = await firstPlayable.future.timeout(
        const Duration(seconds: 2),
      );
      expect(early.map((server) => server.name), ['Fast']);
      expect(() => early.add(early.first), throwsUnsupportedError);
      expect(
        blocked.isCompleted,
        isFalse,
        reason: 'fast provider started before slow response',
      );
      blocked.complete();
      final servers = await resolution;
      expect(servers.map((server) => server.name), ['Slow', 'Fast']);
      expect(snapshots.last.map((server) => server.name), ['Slow', 'Fast']);
      expect(snapshots.last.first.qualities.keys, ['720p']);
      expect(early.map((server) => server.name), ['Fast']);
      expect(servers.first.qualities.keys, ['720p']);
      expect(servers.last.url, endsWith('.mp4'));
      expect(requested.where((path) => path.endsWith('.m3u8')).length, 1);
      expect(
        requested.any((path) => path.endsWith('.ts') || path.endsWith('.m4s')),
        isFalse,
      );
    });

    test('keeps adaptive master separate from fixed renditions', () async {
      final dio = Dio();
      final requestedHosts = <String>[];
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requestedHosts.add(options.uri.host);
            final body = switch (options.uri.host) {
              'shooflive.watch' =>
                '<iframe src="https://provider.example/embed"></iframe>',
              'provider.example' =>
                '''
            <button class="hd_btn" data-url="https://media.example/master.m3u8?sig=sample">auto</button>
            <button class="hd_btn" data-url="https://media.example/720p.m3u8?sig=sample">720p</button>
          ''',
              _ =>
                '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1500000,RESOLUTION=1280x720\n720p.m3u8\n',
            };
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: body,
              ),
            );
          },
        ),
      );
      final servers = await ShoofliveService(
        dio: dio,
      ).fetchPlaybackServers('https://shooflive.watch/episode/demo/servers/');
      expect(servers, hasLength(1));
      expect(
        servers.single.url,
        'https://media.example/master.m3u8?sig=sample',
      );
      expect(servers.single.qualities, {
        '720p': 'https://media.example/720p.m3u8?sig=sample',
      });
      expect(requestedHosts, [
        'shooflive.watch', // Startup destination check.
        'shooflive.watch', // Episode-page fetch.
        'provider.example',
        'media.example',
      ]);
    });

    test('preserves own variant queries and excludes unsafe and ad URLs', () {
      final variants = ShoofliveService.parseHlsVariants('''
#EXTM3U
#EXT-X-STREAM-INF:RESOLUTION=1280x720
720.m3u8?sig=individual
#EXT-X-STREAM-INF:RESOLUTION=854x480
https://other.example/480.m3u8
#EXT-X-STREAM-INF:RESOLUTION=640x360
http://unsafe.example/360.m3u8
#EXT-X-STREAM-INF:RESOLUTION=426x240
https://localhost/240.m3u8
''', masterUri: Uri.parse('https://media.example/master.m3u8?sig=master'));
      expect(variants, {
        '720p': 'https://media.example/720.m3u8?sig=individual',
        '480p': 'https://other.example/480.m3u8',
      });
      final servers = ShoofliveService.parseProviderServers('''
<script id="sp-data" type="application/json">{"servers":[
{"name":"إعلان Sponsored","src":"https://ads.example/embed"},
{"name":"MP4","src":"https://provider.example/mp4"}
]}</script>
''', pageUri: Uri.parse('https://shooof.online/play/demo'));
      expect(servers.map((server) => server.name), ['MP4']);
      expect(
        ShoofliveService.parseLabeledSources('''
file: "https://media.example/video.mp4?sig=sample", label: "720p",
file: "http://unsafe.example/video.m3u8", label: "Auto",
''', pageUri: Uri.parse('https://provider.example/embed')),
        {'720p': 'https://media.example/video.mp4?sig=sample'},
      );
    });

    test('ignores advertised links when wrapper has only ad servers', () {
      final servers = ShoofliveService.parseProviderServers('''
        <a class="sp-key" href="/play/ep?serv=1">إعلان CDNPLUS</a>
        <script id="sp-data" type="application/json">{"servers":[
          {"name":"إعلان CDNPLUS","type":"iframe","src":"https://ads.example/embed"}
        ]}</script>
      ''', pageUri: Uri.parse('https://shooof.online/play/ep'));
      expect(servers, isEmpty);
    });

    test('statically unpacks JWPlayer media without executing scripts', () {
      const packed =
          '''<script>eval(function(p,a,c,k,e,d){while(c--)if(k[c])p=p.replace(new RegExp('\\\\b'+c.toString(a)+'\\\\b','g'),k[c]);return p}('0("1").2({3:[{4:"5"}]})',36,6,'jwplayer|vplayer|setup|sources|file|https://media.example/master.m3u8?token=a%2Fb'.split('|')))</script>''';
      expect(ShooflivePackedStreamExtractor.parse(packed), [
        'https://media.example/master.m3u8?token=a%2Fb',
      ]);
    });

    test('extracts only direct HTTPS media and preserves signed query', () {
      final streams = ShoofliveService.parseDirectStreams('''
        player.src = "https://cdn.example/video/master.m3u8?token=a%2Fb&expires=44";
        file: "http://unsafe.example/video.mp4?token=bad";
        file: "/video/relative.mp4?sig=valid";
      ''', pageUri: Uri.parse('https://cdnplus.org/embed.html?x=1'));

      expect(streams, hasLength(2));
      expect(
        streams.map((stream) => stream.url),
        contains(
          'https://cdn.example/video/master.m3u8?token=a%2Fb&expires=44',
        ),
      );
      expect(
        streams.map((stream) => stream.url),
        contains('https://cdnplus.org/video/relative.mp4?sig=valid'),
      );
      expect(
        streams.any((stream) => stream.url.contains('unsafe.example')),
        isFalse,
      );
    });

    test(
      'keeps explicit episode announcements but excludes generic trailers',
      () {
        final catalogue = ShoofliveService.parseTurkishSeriesPage('''
        <article class="postEp"><a href="/series/active/" title="مسلسل أشرف تيك">
          <img src="https://s1.shooflive.cyou/wp-content/uploads/cover.webp">
          مسلسل أشرف تيك
        </a></article>
        <article class="postEp"><a href="/series/future/" title="مسلسل إيجدرهان">
          قريباً مسلسل إيجدرهان
        </a></article>
      ''', pageUri: Uri.parse('$base/turkish-series/'));
        expect(catalogue, hasLength(1));
        expect(
          catalogue.single.imageUrl,
          '$base/wp-content/uploads/cover.webp',
        );

        final details = ShoofliveService.parseSeriesDetails('''
        <main><div class="info"><h1>مسلسل أشرف تيك</h1>
          <div class="story">قصة المسلسل</div></div>
          <article><a href="/episode/trailer/" title="الحلقة 2 مترجمة">
            إعلان حلقة 2 مسلسل أشرف تيك الحلقة 2 مترجمة
          </a></article>
          <article><a href="/episode/generic-promo/" title="الحلقة 3 مترجمة">
            برومو الحلقة 3 مترجمة
          </a></article>
          <article><a href="/episode/first/" title="الحلقة 1 مترجمة">
            <img data-src="/posters/first.webp"
                 src="data:image/gif;base64,placeholder">
            حلقة 1 مسلسل أشرف تيك الحلقة 1 مترجمة
          </a></article>
        </main>
      ''', pageUri: Uri.parse('$base/series/active/'));
        expect(details?.episodes, hasLength(2));
        expect(details?.episodes.first.title, 'إعلان الحلقة 2 مترجمة');
        expect(
          details?.episodes.first.watchUrl,
          '$base/episode/trailer/servers/',
        );
        expect(details?.episodes.last.title, 'الحلقة 1 مترجمة');
        expect(details?.episodes.last.imageUrl, '$base/posters/first.webp');
        expect(details?.episodes.last.watchUrl, '$base/episode/first/servers/');
      },
    );

    test('rejects non-Shooflive URL hosts and non-HTTPS URLs', () {
      expect(
        ShoofliveService.isShoofliveUrl(
          Uri.parse('https://example.com/series/x'),
        ),
        isFalse,
      );
      expect(
        ShoofliveService.isShoofliveUrl(
          Uri.parse('http://s1.shooflive.cyou/series/x'),
        ),
        isFalse,
      );
      expect(
        ShoofliveService.isShoofliveUrl(
          Uri.parse('https://s1.shooflive.cyou.evil.test/series/x'),
        ),
        isFalse,
      );
      expect(
        ShoofliveService.isShoofliveUrl(
          Uri.parse('https://alt.shooflive.cyou/series/x'),
        ),
        isFalse,
      );
      expect(
        ShoofliveService.isShoofliveUrl(
          Uri.parse('https://s1.shooflive.cyou:8443/series/x'),
        ),
        isFalse,
      );
    });

    test('player navigation allows arbitrary HTTPS redirect destinations', () {
      final episode = Uri.parse('$base/episode/sea-43/servers/');
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://s1.shooflive.cyou/episode/sea-43/servers/?serv=2'),
          episodeUri: episode,
          isMainFrame: true,
        ),
        isTrue,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://shooof.online/albaplayer/show-episode'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isTrue,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://cdnplus.sbs/video'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isTrue,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://cdnplus.org/embed-episode.html'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isTrue,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://d2.shooflive.cfd/episode/sea-43/servers/'),
          episodeUri: episode,
          isMainFrame: true,
        ),
        isTrue,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://m4.shooflive.buzz/episode/sea-43/servers/'),
          episodeUri: episode,
          isMainFrame: true,
        ),
        isTrue,
        reason: 'Shooflive final redirect destinations must be allowed',
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://new-final-host.example/watch'),
          episodeUri: episode,
          isMainFrame: true,
        ),
        isTrue,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('javascript:alert(1)'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isFalse,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://voe.sx/video'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isTrue,
      );
      for (final host in [
        'anafast.cyou',
        'mp4plus.cyou',
        'vidspeeds.org',
        'vk.com',
      ]) {
        expect(
          ShooflivePlayerPage.allowsNavigation(
            Uri.parse('https://$host/embed/test'),
            episodeUri: episode,
            isMainFrame: false,
          ),
          isTrue,
          reason: 'Expected observed dynamic server origin $host',
        );
      }
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://unknown-player.invalid/video'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isTrue,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://alt.cdnplus.sbs/video'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isTrue,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('http://new-final-host.example/video'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isFalse,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://user:secret@new-final-host.example/video'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isFalse,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://cdnplus.sbs:8443/video'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isFalse,
      );
    });
  });
}
