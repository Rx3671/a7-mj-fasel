import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/shooflive_service.dart';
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
        'shooflive.watch',
        'd2.shooflive.cfd',
        'shooflive.watch',
        'd2.shooflive.cfd',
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

    test('rejects redirects to outside the verified hosts', () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            handler.resolve(
              Response<String>(
                requestOptions: request,
                statusCode: 302,
                headers: Headers.fromMap({
                  'location': ['https://untrusted.example/turkish-series/'],
                }),
              ),
            );
          },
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
            if (uri.path == '/turkish-series/') {
              return (
                body:
                    '<article class="postEp"><a href="/series/active/" '
                    'title="مسلسل أشرف تيك"><img src="/poster.webp"></a></article>',
                uri: uri,
              );
            }
            return (
              body:
                  '<main><div class="info"><h1>مسلسل أشرف تيك</h1>'
                  '<div class="story">قصة مترجمة</div></div>'
                  '<a href="/episode/one/" title="الحلقة 1 مترجمة">'
                  'الحلقة 1 مترجمة</a></main>',
              uri: uri,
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
  });

  group('Shooflive catalogue parser', () {
    test('keeps category series and excludes cards marked dubbed', () {
      final movies = ShoofliveService.parseTurkishSeriesPage('''
        <main>
          <article class="postEp">
            <a href="/series/sea/" title="مسلسل هذا البحر سوف يفيض">
              <div class="poster"><img data-src="/posters/sea.webp"></div>
            </a>
          </article>
          <article class="postEp">
            <a href="/series/sea-dub/" title="مسلسل هذا البحر مدبلج">
              <img src="/posters/dub.webp">
            </a>
          </article>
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
      expect(details.episodes.first.imageUrl, '$base/posters/43.webp');
      expect(details.episodes.last.watchUrl, '$base/episode/sea-42/servers/');
    });

    test('filters live-style upcoming shows and episode trailers', () {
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
      expect(catalogue.single.imageUrl, '$base/wp-content/uploads/cover.webp');

      final details = ShoofliveService.parseSeriesDetails('''
        <main><div class="info"><h1>مسلسل أشرف تيك</h1>
          <div class="story">قصة المسلسل</div></div>
          <article><a href="/episode/trailer/" title="الحلقة 2 مترجمة">
            إعلان حلقة 2 مسلسل أشرف تيك الحلقة 2 مترجمة
          </a></article>
          <article><a href="/episode/first/" title="الحلقة 1 مترجمة">
            <img data-src="/posters/first.webp"
                 src="data:image/gif;base64,placeholder">
            حلقة 1 مسلسل أشرف تيك الحلقة 1 مترجمة
          </a></article>
        </main>
      ''', pageUri: Uri.parse('$base/series/active/'));
      expect(details?.episodes, hasLength(1));
      expect(details?.episodes.single.imageUrl, '$base/posters/first.webp');
      expect(details?.episodes.single.watchUrl, '$base/episode/first/servers/');
    });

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
