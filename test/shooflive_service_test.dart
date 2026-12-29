import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;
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
      SharedPreferences.setMockInitialValues({});
      final requested = <Uri>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requested.add(request.uri);
            if (request.uri.host == 'shooflive.vip') {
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
        'shooflive.vip', // Current redirect center.
        'd2.shooflive.cfd', // Verified worker probe.
        'd2.shooflive.cfd', // Catalogue request.
        'd2.shooflive.cfd', // Legacy-card request reuses the worker.
      ]);
    });

    test(
      'keeps the verified worker origin when the canonical redirect drops the archive path',
      () async {
        SharedPreferences.setMockInitialValues({});
        final requested = <Uri>[];
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              requested.add(request.uri);
              if (request.uri.host == 'shooflive.vip' &&
                  request.uri.path == '/turkish-series/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 302,
                    headers: Headers.fromMap({
                      'location': ['https://ds1.shooflive.cfd/'],
                    }),
                  ),
                );
                return;
              }
              if (request.uri.host == 'ds1.shooflive.cfd' &&
                  request.uri.path == '/turkish-series/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 200,
                    data: '<title>ShoofLive</title>',
                  ),
                );
                return;
              }
              if (request.uri.host == 'ds1.shooflive.cfd' &&
                  request.uri.path == '/arabic-series/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 200,
                    data:
                        '<article class="sl-sc"><a '
                        'href="/series/arabic-worker/" '
                        'title="مسلسل من العامل"><img '
                        'src="/uploads/worker.webp"></a></article>',
                  ),
                );
                return;
              }
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.unknown,
                ),
              );
            },
          ),
        );

        final cards = await ShoofliveService(
          dio: dio,
        ).fetchSeriesCategory(ShoofliveSeriesCategory.arabic);

        expect(requested, [
          Uri.parse('https://shooflive.vip/turkish-series/'),
          Uri.parse('https://ds1.shooflive.cfd/turkish-series/'),
          Uri.parse('https://ds1.shooflive.cfd/arabic-series/'),
        ]);
        expect(
          cards.single.contentUrl,
          'https://ds1.shooflive.cfd/series/arabic-worker/',
        );
      },
    );

    test(
      'follows the current ShoofLive VIP alias to the verified worker',
      () async {
        SharedPreferences.setMockInitialValues({});
        final requested = <Uri>[];
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              requested.add(request.uri);
              final host = request.uri.host;
              final path = request.uri.path;
              Response<String> response(
                int status, {
                String? location,
                String? body,
              }) => Response<String>(
                requestOptions: request,
                statusCode: status,
                headers: location == null
                    ? Headers()
                    : Headers.fromMap({
                        'location': [location],
                      }),
                data: body,
              );

              if (host == 'shooflive.vip' && path == '/turkish-series/') {
                handler.resolve(
                  response(
                    302,
                    location: 'https://ds1.shooflive.cfd//turkish-series/',
                  ),
                );
                return;
              }
              if (host == 'ds1.shooflive.cfd' && path == '/turkish-series/') {
                handler.resolve(
                  response(200, body: '<title>ShoofLive</title>'),
                );
                return;
              }
              if (host == 'ds1.shooflive.cfd' && path == '/arabic-series/') {
                handler.resolve(
                  response(
                    200,
                    body:
                        '<article class="sl-sc"><a '
                        'href="/series/arabic-worker/" '
                        'title="مسلسل من العامل"><img '
                        'src="/uploads/worker.webp"></a></article>',
                  ),
                );
                return;
              }
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.unknown,
                ),
              );
            },
          ),
        );

        final cards = await ShoofliveService(
          dio: dio,
        ).fetchSeriesCategory(ShoofliveSeriesCategory.arabic);

        expect(requested, [
          Uri.parse('https://shooflive.vip/turkish-series/'),
          Uri.parse('https://ds1.shooflive.cfd/turkish-series/'),
          Uri.parse('https://ds1.shooflive.cfd/arabic-series/'),
        ]);
        expect(
          cards.single.contentUrl,
          'https://ds1.shooflive.cfd/series/arabic-worker/',
        );
      },
    );

    test(
      'unclassified details do not assume the Turkish-only episode filter',
      () async {
        SharedPreferences.setMockInitialValues({});
        final detailTimeouts = <Duration?>[];
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              if (request.uri.path.startsWith('/series/')) {
                detailTimeouts.add(request.receiveTimeout);
              }
              final body = request.uri.path == '/turkish-series/'
                  ? '<html><head><title>ShoofLive</title></head></html>'
                  : '''
                    <main><h1>مسلسل عربي عام</h1>
                      <article><a href="/episode/arabic-1/" title="الحلقة 1">
                        الحلقة 1
                      </a></article>
                    </main>
                  ''';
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
        final service = ShoofliveService(dio: dio);
        const detailsUrl = 'https://shooflive.vip/series/unclassified/';

        final unclassified = await service.fetchSeriesDetails(detailsUrl);
        final turkish = await service.fetchSeriesDetails(
          detailsUrl,
          sourceCategory: ShoofliveSeriesCategory.turkish.slug,
        );

        expect(unclassified?.episodes, hasLength(1));
        expect(turkish?.episodes, isEmpty);
        expect(detailTimeouts, [
          const Duration(seconds: 20),
          const Duration(seconds: 20),
        ]);
      },
    );

    test('follows the reported iPhone m4 Shooflive redirect', () async {
      final requested = <Uri>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requested.add(request.uri);
            if (request.uri.host == 'shooflive.vip') {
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
        'shooflive.vip', // Origin verification.
        'm4.shooflive.buzz', // Verified worker verification page.
        'm4.shooflive.buzz', // Category content uses the verified origin.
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
              if (request.uri.host == 'shooflive.vip') {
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
          'shooflive.vip',
          'p1.shooflive.cfd',
          'p1.shooflive.cfd',
        ]);
        expect(
          requested.map((uri) => uri.path),
          everyElement('/turkish-series/'),
        );
        expect(
          cards.single.contentUrl,
          'https://p1.shooflive.cfd/series/active/',
        );
      },
    );

    test(
      'normalizes the VIP double-slash redirect before loading Arabic cards',
      () async {
        SharedPreferences.setMockInitialValues({});
        final requestedPaths = <String>[];
        final requestedUris = <Uri>[];
        var arabicArchiveRequests = 0;
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              final path = request.uri.path;
              requestedPaths.add(path);
              requestedUris.add(request.uri);
              if (path == '/turkish-series/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 200,
                    data: '<title>ShoofLive</title>',
                  ),
                );
                return;
              }
              if (path == '/arabic-series/') {
                arabicArchiveRequests++;
                if (arabicArchiveRequests == 1) {
                  handler.resolve(
                    Response<String>(
                      requestOptions: request,
                      statusCode: 302,
                      headers: Headers.fromMap({
                        'location': [
                          'https://ds1.shooflive.cfd//arabic-series/?worker=1&token=a%2Bb',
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
                          '<article class="sl-sc"><a '
                          'href="/series/arabic-example/" '
                          'title="مسلسل عربي"><img '
                          'src="/uploads/thumb.webp"></a></article>',
                    ),
                  );
                }
                return;
              }
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.unknown,
                ),
              );
            },
          ),
        );

        final cards = await ShoofliveService(
          dio: dio,
        ).fetchSeriesCategory(ShoofliveSeriesCategory.arabic);

        expect(requestedPaths, [
          '/turkish-series/',
          '/arabic-series/',
          '/arabic-series/',
        ]);
        expect(
          requestedUris.last.toString(),
          'https://ds1.shooflive.cfd/arabic-series/?worker=1&token=a%2Bb',
        );
        expect(cards.single.title, 'مسلسل عربي');
        expect(
          cards.single.imageUrl,
          'https://ds1.shooflive.cfd/uploads/thumb.webp',
        );
      },
    );

    test(
      'does not treat a genuine redirect to worker home as an archive',
      () async {
        SharedPreferences.setMockInitialValues({});
        final requested = <Uri>[];
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              requested.add(request.uri);
              final host = request.uri.host;
              final path = request.uri.path;
              if (host == 'shooflive.vip' && path == '/turkish-series/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 200,
                    data: '<title>ShoofLive</title>',
                  ),
                );
              } else if (host == 'shooflive.vip' && path == '/arabic-series/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 302,
                    headers: Headers.fromMap({
                      'location': ['https://ds1.shooflive.cfd/'],
                    }),
                  ),
                );
              } else if (host == 'ds1.shooflive.cfd' && path == '/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 200,
                    data:
                        '<article class="sl-sc"><a href="/series/home/" '
                        'title="بطاقة من الرئيسية">بطاقة</a></article>',
                  ),
                );
              } else {
                handler.reject(
                  DioException(
                    requestOptions: request,
                    type: DioExceptionType.unknown,
                  ),
                );
              }
            },
          ),
        );
        final service = ShoofliveService(dio: dio);
        await expectLater(
          service.fetchSeriesCategory(ShoofliveSeriesCategory.arabic),
          throwsStateError,
        );
        expect(requested.map((uri) => uri.path), [
          '/turkish-series/',
          '/arabic-series/',
          '/',
        ]);
        expect(service.baseUrl, ShoofliveService.canonicalBaseUrl);
      },
    );

    test(
      'catalogue pages stay on HTTP after a worker connection failure',
      () async {
        SharedPreferences.setMockInitialValues({});
        final requested = <Uri>[];
        final browserRequested = <Uri>[];
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              requested.add(request.uri);
              final host = request.uri.host;
              final path = request.uri.path;
              if (host == 'shooflive.vip' && path == '/turkish-series/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 200,
                    data: '<title>ShoofLive</title>',
                  ),
                );
              } else if (host == 'shooflive.vip' && path == '/arabic-series/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 302,
                    headers: Headers.fromMap({
                      'location': ['https://ds1.shooflive.cfd//arabic-series/'],
                    }),
                  ),
                );
              } else {
                handler.reject(
                  DioException(
                    requestOptions: request,
                    type: DioExceptionType.connectionError,
                  ),
                );
              }
            },
          ),
        );
        final service = ShoofliveService(
          dio: dio,
          browserLoader: (uri) async {
            browserRequested.add(uri);
            return (
              body:
                  '<article class="sl-sc"><a href="/series/from-browser/" '
                  'title="مسلسل عربي"><img src="/poster.webp"></a></article>',
              uri: uri,
            );
          },
        );
        await expectLater(
          service.fetchSeriesCategory(ShoofliveSeriesCategory.arabic),
          throwsA(isA<DioException>()),
        );
        expect(requested.any((uri) => uri.path.startsWith('//')), isFalse);
        expect(browserRequested, isEmpty);
      },
    );

    test('does not fetch arbitrary hosts from a catalogue redirect', () async {
      SharedPreferences.setMockInitialValues({});
      final requested = <Uri>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requested.add(request.uri);
            if (request.uri.path == '/turkish-series/') {
              handler.resolve(
                Response<String>(
                  requestOptions: request,
                  statusCode: 200,
                  data: '<title>ShoofLive</title>',
                ),
              );
            } else {
              handler.resolve(
                Response<String>(
                  requestOptions: request,
                  statusCode: 302,
                  headers: Headers.fromMap({
                    'location': [
                      'https://shooflive.vip.evil.test//arabic-series/',
                    ],
                  }),
                ),
              );
            }
          },
        ),
      );
      await expectLater(
        ShoofliveService(
          dio: dio,
        ).fetchSeriesCategory(ShoofliveSeriesCategory.arabic),
        throwsStateError,
      );
      expect(requested.map((uri) => uri.host), [
        'shooflive.vip',
        'shooflive.vip',
      ]);
    });

    test(
      'reports an absent category document as failure, not empty list',
      () async {
        SharedPreferences.setMockInitialValues({});
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) => handler.resolve(
              Response<String>(
                requestOptions: request,
                statusCode: 200,
                data: request.uri.path == '/turkish-series/'
                    ? '<title>Catalog</title>'
                    : '',
              ),
            ),
          ),
        );

        await expectLater(
          ShoofliveService(dio: dio).fetchTurkishSeries(),
          throwsStateError,
        );
      },
    );

    test(
      'reports unrecognized category markup instead of empty success',
      () async {
        SharedPreferences.setMockInitialValues({});
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) => handler.resolve(
              Response<String>(
                requestOptions: request,
                statusCode: 200,
                data: request.uri.path == '/turkish-series/'
                    ? '<html><head><title>ShoofLive</title></head></html>'
                    : '<html><main><h1>مسلسلات عربية</h1>'
                          '<div class="unexpected-layout">No archive cards</div>'
                          '</main></html>',
              ),
            ),
          ),
        );

        await expectLater(
          ShoofliveService(
            dio: dio,
          ).fetchSeriesCategory(ShoofliveSeriesCategory.arabic),
          throwsStateError,
        );
      },
    );

    test('accepts an explicit empty archive state', () async {
      SharedPreferences.setMockInitialValues({});
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) => handler.resolve(
            Response<String>(
              requestOptions: request,
              statusCode: 200,
              data: request.uri.path == '/turkish-series/'
                  ? '<html><head><title>ShoofLive</title></head></html>'
                  : '<main><h1>مسلسلات عربية</h1>'
                        '<div class="no-results">لا توجد مسلسلات</div></main>',
            ),
          ),
        ),
      );

      expect(
        await ShoofliveService(
          dio: dio,
        ).fetchSeriesCategory(ShoofliveSeriesCategory.arabic),
        isEmpty,
      );
    });

    test(
      'reports unrecognized homepage markup instead of an empty hero',
      () async {
        SharedPreferences.setMockInitialValues({});
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) => handler.resolve(
              Response<String>(
                requestOptions: request,
                statusCode: 200,
                data:
                    '<html><body><main>Changed homepage layout</main></body></html>',
              ),
            ),
          ),
        );

        await expectLater(
          ShoofliveService(dio: dio).fetchHomeFeaturedContent(),
          throwsStateError,
        );
      },
    );

    test(
      'reports a challenge page as a failure, not an empty category',
      () async {
        SharedPreferences.setMockInitialValues({});
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) => handler.resolve(
              Response<String>(
                requestOptions: request,
                statusCode: 200,
                data:
                    '<html><head><title>Just a moment...</title></head>'
                    '<body>Checking your browser</body></html>',
              ),
            ),
          ),
        );

        await expectLater(
          ShoofliveService(dio: dio).fetchTurkishSeries(),
          throwsStateError,
        );
      },
    );

    test('rejects a public HTTPS redirect outside ShoofLive hosts', () async {
      final requestedHosts = <String>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requestedHosts.add(request.uri.host);
            handler.resolve(
              Response<String>(
                requestOptions: request,
                statusCode: 302,
                headers: Headers.fromMap({
                  'location': ['https://redirected.example/turkish-series/'],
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
      expect(requestedHosts, ['shooflive.vip', 'shooflive.vip']);
    });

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
      'catalogue and detail transport failures never invoke WebView',
      () async {
        SharedPreferences.setMockInitialValues({});
        final dio = Dio();
        var originProbePending = true;
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              if (request.uri.path == '/turkish-series/' && originProbePending) {
                originProbePending = false;
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 200,
                    data: '<title>ShoofLive</title>',
                  ),
                );
                return;
              }
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.connectionError,
                ),
              );
            },
          ),
        );
        var browserCalls = 0;
        final service = ShoofliveService(
          dio: dio,
          browserLoader: (_) async {
            browserCalls++;
            return (
              body: '<main><h1>browser result</h1></main>',
              uri: Uri.parse('https://ds1.shooflive.cfd/series/active/'),
            );
          },
        );
        await expectLater(
          service.fetchTurkishSeries(),
          throwsA(isA<DioException>()),
        );
        await expectLater(
          service.fetchSeriesDetails('https://shooflive.vip/series/active/'),
          throwsA(isA<DioException>()),
        );
        expect(browserCalls, 0);
      },
    );

    test(
      'does not open WebView for failed ShoofLive archive requests',
      () async {
        SharedPreferences.setMockInitialValues({});
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              if (request.uri.path == '/turkish-series/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 200,
                    data: '<title>ShoofLive</title>',
                  ),
                );
                return;
              }
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.connectionError,
                ),
              );
            },
          ),
        );
        var browserCalls = 0;
        final service = ShoofliveService(
          dio: dio,
          browserLoader: (_) async {
            browserCalls++;
            return (
              body:
                  '<article class="sl-sc"><a '
                  'href="/series/home-card/" '
                  'title="بطاقة من الصفحة الرئيسية"><img '
                  'src="/uploads/home.webp"></a></article>',
              uri: Uri.parse('https://ds1.shooflive.cfd/'),
            );
          },
        );

        await expectLater(
          service.fetchSeriesCategory(ShoofliveSeriesCategory.arabic),
          throwsA(isA<DioException>()),
        );
        await expectLater(
          service.fetchSeriesCategory(ShoofliveSeriesCategory.asian),
          throwsA(isA<DioException>()),
        );
        expect(browserCalls, 0);
        expect(service.baseUrl, ShoofliveService.canonicalBaseUrl);
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getString('shooflive_resolved_origin'),
          ShoofliveService.canonicalBaseUrl,
        );
      },
    );

    test('does not use rendered browser HTML for series details', () async {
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
      var browserCalls = 0;
      final service = ShoofliveService(
        dio: dio,
        browserLoader: (_) async {
          browserCalls++;
          return (
            body: '<main><h1>مسلسل مترجم</h1></main>',
            uri: Uri.parse('https://m4.shooflive.buzz/series/final/'),
          );
        },
      );

      await expectLater(
        service.fetchSeriesDetails('https://d2.shooflive.cfd/series/original/'),
        throwsA(isA<DioException>()),
      );
      expect(browserCalls, 0);
    });

    test('does not open WebView for any catalogue host', () async {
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
      var browserCalls = 0;
      final service = ShoofliveService(
        dio: dio,
        browserLoader: (_) async {
          browserCalls++;
          return (
            body:
                '<article class="postEp"><a href="/series/fake/">Fake</a></article>',
            uri: Uri.parse('https://redirected.example/turkish-series/'),
          );
        },
      );

      await expectLater(
        service.fetchTurkishSeries(),
        throwsA(isA<DioException>()),
      );
      expect(browserCalls, 0);
    });

    test(
      'does not load a browser error page for a failed HTTP request',
      () async {
        SharedPreferences.setMockInitialValues({});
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
        var browserFallbackCalls = 0;
        final service = ShoofliveService(
          dio: dio,
          browserLoader: (_) async {
            browserFallbackCalls++;
            return (
              body: '<article><a href="/series/fake/">Fake</a></article>',
              uri: Uri.parse('chrome-error://chromewebdata/'),
            );
          },
        );

        await expectLater(
          service.fetchTurkishSeries(),
          throwsA(isA<DioException>()),
        );
        expect(browserFallbackCalls, 0);
        await expectLater(
          service.fetchTurkishSeries(),
          throwsA(isA<DioException>()),
        );
        expect(browserFallbackCalls, 0);
      },
    );

    test(
      'concurrent ShoofLive HTTP failures do not invoke a browser',
      () async {
        SharedPreferences.setMockInitialValues({});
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
        var browserFallbackCalls = 0;
        final service = ShoofliveService(
          dio: dio,
          browserLoader: (_) async {
            browserFallbackCalls++;
            await Future<void>.delayed(const Duration(milliseconds: 20));
            return null;
          },
        );

        Future<bool> requestFailed(String path) async {
          try {
            await service.fetchPublicHtmlPath(path);
            return false;
          } on DioException {
            return true;
          }
        }

        expect(
          await Future.wait([
            requestFailed('/category-one/'),
            requestFailed('/category-two/'),
          ]),
          [true, true],
        );
        expect(browserFallbackCalls, 0);
      },
    );

    test(
      'logs the native failure type without leaking exception details',
      () async {
        SharedPreferences.setMockInitialValues({});
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              if (request.uri.path == '/turkish-series/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 200,
                    data: '<title>ShoofLive</title>',
                  ),
                );
                return;
              }
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.unknown,
                  error: StateError('secret?token=signed-value'),
                ),
              );
            },
          ),
        );
        var browserCalls = 0;
        final service = ShoofliveService(
          dio: dio,
          browserLoader: (requested) async {
            browserCalls++;
            return (body: '<main>Browser document</main>', uri: requested);
          },
        );
        final logs = <String>[];
        final previousDebugPrint = debugPrint;
        debugPrint = (message, {wrapWidth}) => logs.add(message ?? '');
        try {
          await expectLater(
            service.fetchPublicHtmlPath('/probe/'),
            throwsA(isA<DioException>()),
          );
        } finally {
          debugPrint = previousDebugPrint;
        }
        expect(logs.any((line) => line.contains('cause=StateError')), isTrue);
        expect(logs.join(' '), isNot(contains('signed-value')));
        expect(browserCalls, 0);
      },
    );

    test(
      'retries a stale worker path once through the canonical origin',
      () async {
        SharedPreferences.setMockInitialValues({
          'shooflive_resolved_origin': 'https://d2.shooflive.cfd',
        });
        final requested = <Uri>[];
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              requested.add(request.uri);
              if (request.uri.host == 'shooflive.vip' &&
                  request.uri.path == '/turkish-series/') {
                handler.reject(
                  DioException(
                    requestOptions: request,
                    type: DioExceptionType.connectionError,
                  ),
                );
                return;
              }
              if (request.uri.host == 'd2.shooflive.cfd') {
                handler.reject(
                  DioException(
                    requestOptions: request,
                    type: DioExceptionType.connectionError,
                  ),
                );
                return;
              }
              if (request.uri.host == 'shooflive.vip') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 302,
                    headers: Headers.fromMap({
                      'location': ['https://m4.shooflive.buzz/probe/'],
                    }),
                  ),
                );
                return;
              }
              handler.resolve(
                Response<String>(
                  requestOptions: request,
                  statusCode: 200,
                  data: '<main>Fresh worker content</main>',
                ),
              );
            },
          ),
        );

        final service = ShoofliveService(dio: dio);
        final page = await service.fetchPublicHtmlPath('/probe/');

        expect(page?.body, '<main>Fresh worker content</main>');
        expect(page?.uri.host, 'm4.shooflive.buzz');
        expect(requested.map((uri) => '${uri.host}${uri.path}'), [
          'shooflive.vip/turkish-series/',
          'd2.shooflive.cfd/probe/',
          'shooflive.vip/probe/',
          'm4.shooflive.buzz/probe/',
        ]);
        expect(service.baseUrl, 'https://m4.shooflive.buzz');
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
            uri: Uri.parse('https://shooflive.vip/turkish-series/'),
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
              if (request.uri.host == 'shooflive.vip') {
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
          'shooflive.vip',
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
                  statusCode: request.uri.host == 'shooflive.vip' ? 302 : 200,
                  headers: request.uri.host == 'shooflive.vip'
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

    test(
      'rejects an unreachable worker without poisoning the saved origin',
      () async {
        SharedPreferences.setMockInitialValues({});
        final nativeRequests = <Uri>[];
        final browserRequests = <Uri>[];
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              nativeRequests.add(request.uri);
              if (request.uri.host == 'shooflive.vip') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 302,
                    headers: Headers.fromMap({
                      'location': ['//ds2.shooflive.cfd/${request.uri.path}'],
                    }),
                  ),
                );
                return;
              }
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.unknown,
                  error: const _HandshakeFailure(),
                ),
              );
            },
          ),
        );
        final service = ShoofliveService(
          dio: dio,
          browserLoader: (uri) async {
            browserRequests.add(uri);
            final body = uri.path == '/turkish-series/'
                ? '<title>ShoofLive</title>'
                : '<article class="sl-sc"><a '
                      'href="/series/browser-worker/" '
                      'title="مسلسل عربي"><img '
                      'src="/uploads/browser-worker.webp"></a></article>';
            return (body: body, uri: uri);
          },
        );

        await expectLater(
          service.fetchSeriesCategory(ShoofliveSeriesCategory.arabic),
          throwsA(isA<DioException>()),
        );

        expect(nativeRequests, [
          Uri.parse('https://shooflive.vip/turkish-series/'),
          Uri.parse('https://ds2.shooflive.cfd/turkish-series/'),
          Uri.parse('https://shooflive.vip/arabic-series/'),
          Uri.parse('https://ds2.shooflive.cfd/arabic-series/'),
        ]);
        expect(browserRequests, isEmpty);
        expect(service.baseUrl, ShoofliveService.canonicalBaseUrl);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('shooflive_resolved_origin'), isNull);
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

    test('parses current ds1 search cards', () {
      final results = ShoofliveService.parseSearchPage('''
        <main>
          <article class="sl-sc">
            <a href="/series/current-search-result/">
              <img data-src="/images/search-result.webp">
              <span class="sl-tx">نتيجة البحث الحالية</span>
            </a>
          </article>
        </main>
        ''', pageUri: Uri.parse('https://ds1.shooflive.cfd/?s=اشرف'));

      expect(results, hasLength(1));
      expect(results.single.title, 'نتيجة البحث الحالية');
      expect(
        results.single.contentUrl,
        'https://ds1.shooflive.cfd/series/current-search-result/',
      );
      expect(
        results.single.imageUrl,
        'https://ds1.shooflive.cfd/images/search-result.webp',
      );
    });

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

    test('scrapes the upcoming marker from a ShoofLive category card', () {
      final movies = ShoofliveService.parseSeriesCategoryPage(
        '''
        <main>
          <article class="sl-sc">
            <a href="/series/coming-soon/" title="مسلسل قادم">
              <span class="sl-cv"><em class="sl-bd">قريبًا</em></span>
              <img src="/posters/coming-soon.webp">
            </a>
          </article>
        </main>
        ''',
        pageUri: Uri.parse('$base/turkish-series/'),
        category: ShoofliveSeriesCategory.turkish,
      );

      expect(movies, hasLength(1));
      expect(movies.single.isUpcoming, isTrue);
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

    test('parses the live ds1 ShoofLive archive card structure', () {
      final pageUri = Uri.parse('https://ds1.shooflive.cfd/turkish-series/');
      final movies = ShoofliveService.parseSeriesCategoryPage(
        '''
        <main><div class="sl-sg">
          <article class="sl-sc">
            <a href="/series/live-dom-card/">
              <span class="sl-cv"></span>
              <img data-src="/images/live-dom-poster.webp">
              <span class="sl-tx">مسلسل تجريبي مترجم</span>
            </a>
          </article>
          <article class="sl-card-v3">
            <a href="/series/future-wrapper/">
              <img src="/images/future-wrapper.webp">
              <span>بطاقة بغلاف جديد</span>
            </a>
          </article>
        </div></main>
        ''',
        pageUri: pageUri,
        category: ShoofliveSeriesCategory.turkish,
      );

      expect(movies, hasLength(2));
      expect(movies.first.title, 'مسلسل تجريبي مترجم');
      expect(
        movies.first.contentUrl,
        '${pageUri.origin}/series/live-dom-card/',
      );
      expect(
        movies.first.imageUrl,
        '${pageUri.origin}/images/live-dom-poster.webp',
      );
      expect(movies.first.sourceCategory, 'turkish-series');
      expect(
        movies.last.contentUrl,
        '${pageUri.origin}/series/future-wrapper/',
      );
      expect(
        movies.last.imageUrl,
        '${pageUri.origin}/images/future-wrapper.webp',
      );
    });

    test('uses lazy responsive artwork instead of the placeholder source', () {
      final pageUri = Uri.parse('https://ds1.shooflive.cfd/turkish-series/');
      final movies = ShoofliveService.parseSeriesCategoryPage(
        '''
        <article class="sl-sc">
          <a href="/series/responsive/" title="مسلسل صورة متجاوبة">
            <picture>
              <source media="(min-width: 768px)"
                data-srcset="/images/poster-small.webp 480w, /images/poster-large.webp 960w">
              <img src="data:image/gif;base64,R0lGODlhAQABAAD/ACwAAAAAAQABAAACADs=" alt="">
            </picture>
          </a>
        </article>
        <article class="sl-sc">
          <a href="/series/background/" title="مسلسل خلفية">
            <div class="poster" style="background-image:url('/images/background.webp')"></div>
          </a>
        </article>
        ''',
        pageUri: pageUri,
        category: ShoofliveSeriesCategory.turkish,
      );

      expect(movies, hasLength(2));
      expect(
        movies.first.imageUrl,
        'https://ds1.shooflive.cfd/images/poster-large.webp',
      );
      expect(
        movies.last.imageUrl,
        'https://ds1.shooflive.cfd/images/background.webp',
      );
    });

    test('drops unsafe artwork URLs from catalogue cards', () {
      final pageUri = Uri.parse('https://ds1.shooflive.cfd/arabic-series/');
      const html = '''
        <article class="sl-sc">
          <a href="/series/safe-series/" title="مسلسل آمن">
            <img data-src="http://127.0.0.1/private.webp">
          </a>
        </article>
      ''';

      final items = ShoofliveService.parseSeriesCategoryPage(
        html,
        pageUri: pageUri,
        category: ShoofliveSeriesCategory.arabic,
      );

      expect(items, hasLength(1));
      expect(items.single.imageUrl, isEmpty);
    });

    test('parses current short-series cards with movie permalinks', () {
      final pageUri = Uri.parse('https://ds1.shooflive.cfd/short-series/');
      const html = '''
        <article class="hc">
          <a href="/movies/short-series-example/">
            <img data-src="/images/short-series-example.webp">
            <span>عمل قصير</span>
          </a>
        </article>
      ''';

      final shortSeries = ShoofliveService.parseSeriesCategoryPage(
        html,
        pageUri: pageUri,
        category: ShoofliveSeriesCategory.short,
      );
      final arabicSeries = ShoofliveService.parseSeriesCategoryPage(
        html,
        pageUri: pageUri,
        category: ShoofliveSeriesCategory.arabic,
      );

      expect(shortSeries, hasLength(1));
      expect(
        shortSeries.single.contentUrl,
        '${pageUri.origin}/movies/short-series-example/',
      );
      expect(shortSeries.single.sourceCategory, 'short-series');
      expect(arabicSeries, isEmpty);
    });

    test(
      'selects the immediate Shooflive episode even when rows are newest-first',
      () {
        final episodes = [
          Episode(
            title: 'الحلقة 3 مترجمة',
            watchUrl: 'https://shooflive.vip/episode/sea-ep-3/servers/',
            source: ContentSource.shooflive,
          ),
          Episode(
            title: 'الحلقة 2 مترجمة',
            watchUrl: 'https://shooflive.vip/episode/sea-ep-2/servers/',
            source: ContentSource.shooflive,
          ),
        ];

        expect(
          ShoofliveService.nextEpisodeAfter(episodes, 1)?.watchUrl,
          'https://shooflive.vip/episode/sea-ep-2/servers/',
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
          <article class="postEp">
            <a href="/series/coming-soon/" title="مسلسل قادم">
              <em class="sl-bd">قريبًا</em>
              <img src="/posters/coming-soon.webp">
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

      expect(movies, hasLength(2));
      expect(movies.first.source, ContentSource.shooflive);
      expect(movies.first.title, 'مسلسل هذا البحر سوف يفيض');
      expect(movies.first.isUpcoming, isFalse);
      expect(movies.first.contentUrl, '$base/series/sea/');
      expect(movies.first.imageUrl, '$base/posters/sea.webp');
      expect(movies.last.title, 'مسلسل قادم');
      expect(movies.last.isUpcoming, isTrue);
    });

    test('recognizes upcoming status on series details', () {
      final details = ShoofliveService.parseSeriesDetails('''
        <main>
          <div class="info"><h1>مسلسل قادم</h1></div>
          <em class="sl-bd">قريبًا</em>
        </main>
        ''', pageUri: Uri.parse('$base/series/coming-soon/'));

      expect(details, isNotNull);
      expect(details!.status, 'قريبًا');
      expect(details.episodes, isEmpty);
    });

    test('parses ShoofLive cast cards for the details tab', () {
      final details = ShoofliveService.parseSeriesDetails('''
        <main>
          <div class="info"><h1>مسلسل أشرف تيك</h1></div>
          <div class="sv-cr" id="sv-cr">
            <a href="https://ds1.shooflive.cfd/actor/cagatay-ulusoy/"
               title="تشاغاتاي أولوسوي">
              <span class="sv-cw">
                <span class="sv-cf"><span class="sv-ci">
                  <img src="https://ds1.shooflive.cfd/uploads/actors/tmdb-p1252061.webp"
                       alt="تشاغاتاي أولوسوي">
                </span></span>
                <span class="sv-cm" aria-hidden="true">
                  <span class="sv-ci">
                    <img src="https://ds1.shooflive.cfd/uploads/actors/tmdb-p1252061.webp"
                         alt="">
                  </span>
                </span>
              </span>
              <b>تشاغاتاي أولوسوي</b><small>أشرف تيك</small>
            </a>
            <a href="https://ds1.shooflive.cfd/actor/aybuke-pusat/"
               title="أيبوكه بوسات">
              <span class="sv-cw"><span class="sv-ci">
                <img src="https://ds1.shooflive.cfd/uploads/actors/tmdb-p1983031.webp"
                     alt="أيبوكه بوسات">
              </span></span>
              <b>أيبوكه بوسات</b><small>ديرين</small>
            </a>
          </div>
        </main>
        ''', pageUri: Uri.parse('https://ds1.shooflive.cfd/series/esref-tek/'));

      expect(details, isNotNull);
      expect(details!.cast, hasLength(2));
      expect(details.cast.first.realName, 'تشاغاتاي أولوسوي');
      expect(details.cast.first.characterName, 'أشرف تيك');
      expect(
        details.cast.first.imageUrl,
        'https://ds1.shooflive.cfd/uploads/actors/tmdb-p1252061.webp',
      );
      expect(details.cast.first.profileUrl, isNull);
      expect(details.cast.last.realName, 'أيبوكه بوسات');
      expect(details.cast.last.characterName, 'ديرين');
      expect(
        details.cast.last.imageUrl,
        'https://ds1.shooflive.cfd/uploads/actors/tmdb-p1983031.webp',
      );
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

    test('reads translated status from the current encoded episode URL', () {
      final details = ShoofliveService.parseSeriesDetails('''
        <main>
          <h1>مسلسل أشرف تيك</h1>
          <meta property="og:image" content="/images/series.webp">
          <ul class="sv-fx">
            <li title="سنة الإصدار"><bdi>2026</bdi></li>
            <li title="البلد"><bdi>تركي</bdi></li>
            <li title="الحالة"><bdi>مستمر</bdi></li>
            <li title="المواسم"><bdi>موسم واحد</bdi></li>
            <li title="الحلقات"><bdi>5 حلقات</bdi></li>
            <li title="اللغة"><bdi>مترجم</bdi></li>
          </ul>
          <div class="kz-st sv-st kz-open" id="kz-story">
            <p>قصة أشرف تيك من القالب الحالي.</p>
          </div>
          <article class="hc">
            <a title="شاهد الحلقة 2"
              href="/episode/esref-2-%D9%85%D8%AA%D8%B1%D8%AC%D9%85%D8%A9/">
              شاهد الحلقة 2
            </a>
          </article>
          <article class="hc">
            <a title="شاهد الحلقة 1"
              href="/episode/esref-1-%D9%85%D8%AF%D8%A8%D9%84%D8%AC%D8%A9/">
              شاهد الحلقة 1
            </a>
          </article>
        </main>
        ''', pageUri: Uri.parse('https://ds1.shooflive.cfd/series/esref-tek/'));

      expect(details, isNotNull);
      expect(details!.imageUrl, 'https://ds1.shooflive.cfd/images/series.webp');
      expect(details.description, 'قصة أشرف تيك من القالب الحالي.');
      expect(details.year, '2026');
      expect(details.countries, ['تركي']);
      expect(details.status, 'مستمر');
      expect(details.seasonCount, 'موسم واحد');
      expect(details.episodeCount, '5 حلقات');
      expect(details.languages, ['مترجم']);
      expect(details.episodes, hasLength(1));
      expect(details.episodes.single.title, 'الحلقة 2 مترجمة');
      expect(details.episodes.single.episodeNumber, 2);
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

    test(
      'reports an empty player page separately from provider failure',
      () async {
        SharedPreferences.setMockInitialValues({});
        final paths = <String>[];
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              paths.add(options.uri.path);
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: options.uri.path == '/turkish-series/'
                      ? '<html><head><title>ShoofLive</title></head></html>'
                      : '<main><div class="changed-player-layout">No player iframe</div></main>',
                ),
              );
            },
          ),
        );

        final result = await ShoofliveService(dio: dio).resolvePlaybackServers(
          'https://shooflive.vip/episode/layout-change/servers/',
        );

        expect(result.status, ShooflivePlaybackStatus.noPublishedPlayers);
        expect(result.servers, isEmpty);
        expect(paths, [
          '/turkish-series/', // Public-origin check.
          '/episode/layout-change/',
          '/episode/layout-change/servers/',
        ]);
      },
    );

    test(
      'playback episode documents remain HTTP-only after transport failure',
      () async {
        SharedPreferences.setMockInitialValues({});
        var browserFallbackCalls = 0;
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              if (options.uri.path == '/turkish-series/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: options,
                    statusCode: 200,
                    data: '<html><head><title>ShoofLive</title></head></html>',
                  ),
                );
                return;
              }
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionError,
                ),
              );
            },
          ),
        );

        final result =
            await ShoofliveService(
              dio: dio,
              browserLoader: (uri) async {
                browserFallbackCalls++;
                return (
                  body:
                      '<iframe src="https://video.example/movie.mp4"></iframe>',
                  uri: uri,
                );
              },
            ).resolvePlaybackServers(
              'https://shooflive.vip/episode/network-error/servers/',
            );

        expect(result.status, ShooflivePlaybackStatus.sourceUnavailable);
        expect(result.servers, isEmpty);
        expect(browserFallbackCalls, 0);
      },
    );

    test(
      'playback does not use browser documents for the episode route',
      () async {
        for (final landing in [
          'https://ds1.shooflive.cfd/',
          'https://ds1.shooflive.cfd/episode/another/',
          'https://advertiser.example/episode/test/',
        ]) {
          SharedPreferences.setMockInitialValues({});
          var browserCalls = 0;
          final dio = Dio();
          dio.interceptors.add(
            InterceptorsWrapper(
              onRequest: (request, handler) {
                if (request.uri.path == '/turkish-series/') {
                  handler.resolve(
                    Response<String>(
                      requestOptions: request,
                      statusCode: 200,
                      data: '<title>ShoofLive</title>',
                    ),
                  );
                  return;
                }
                handler.reject(
                  DioException(
                    requestOptions: request,
                    type: DioExceptionType.unknown,
                    error: StateError('native transport closed'),
                  ),
                );
              },
            ),
          );
          final result = await ShoofliveService(
            dio: dio,
            browserLoader: (_) async {
              browserCalls++;
              return (
                body: '<iframe src="https://video.example/movie.mp4"></iframe>',
                uri: Uri.parse(landing),
              );
            },
          ).resolvePlaybackServers('https://shooflive.vip/episode/test/servers/');
          expect(result.status, ShooflivePlaybackStatus.sourceUnavailable);
          expect(result.servers, isEmpty);
          expect(browserCalls, 0);
        }
      },
    );

    test(
      'browser is not used before an HTTP episode page discovers a player',
      () async {
        SharedPreferences.setMockInitialValues({});
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              if (request.uri.path == '/turkish-series/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    statusCode: 200,
                    data: '<title>ShoofLive</title>',
                  ),
                );
                return;
              }
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.connectionError,
                ),
              );
            },
          ),
        );
        var browserCalls = 0;
        final result = await ShoofliveService(
          dio: dio,
          browserLoader: (requested) async {
            browserCalls++;
            return (
              body: '<iframe src="https://player.example/watch"></iframe>',
              uri: requested,
            );
          },
        ).resolvePlaybackServers('https://shooflive.vip/episode/test/servers/');
        expect(result.status, ShooflivePlaybackStatus.sourceUnavailable);
        expect(browserCalls, 0);
      },
    );

    test(
      'uses WebView only after HTTP reaches a public player server',
      () async {
        SharedPreferences.setMockInitialValues({});
        final requested = <Uri>[];
        final browserRequests = <Uri>[];
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requested.add(options.uri);
              if (options.uri.path == '/turkish-series/') {
                handler.resolve(
                  Response<String>(
                    requestOptions: options,
                    statusCode: 200,
                    data: '<title>ShoofLive</title>',
                  ),
                );
                return;
              }
              if (options.uri.host == 'shooflive.vip' &&
                  options.uri.path.startsWith('/episode/')) {
                handler.resolve(
                  Response<String>(
                    requestOptions: options,
                    statusCode: 200,
                    data:
                        '<div class="getEmbed"><iframe '
                        'src="https://player.example/watch"></iframe></div>',
                  ),
                );
                return;
              }
              if (options.uri.host == 'player.example') {
                handler.reject(
                  DioException(
                    requestOptions: options,
                    type: DioExceptionType.connectionError,
                  ),
                );
                return;
              }
              if (options.uri.host == 'cdn.example') {
                handler.resolve(
                  Response<String>(
                    requestOptions: options,
                    statusCode: 200,
                    data: '#EXTM3U\\n',
                  ),
                );
                return;
              }
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionError,
                ),
              );
            },
          ),
        );
        final result =
            await ShoofliveService(
              dio: dio,
              browserLoader: (uri) async {
                browserRequests.add(uri);
                return (
                  body:
                      '<script>file: "https://cdn.example/master.m3u8", '
                      'label: "720p";</script>',
                  uri: uri,
                );
              },
            ).resolvePlaybackServers(
              'https://shooflive.vip/episode/webview-player/servers/',
            );

        expect(result.status, ShooflivePlaybackStatus.ready);
        expect(result.servers.single.url, 'https://cdn.example/master.m3u8');
        expect(browserRequests, [Uri.parse('https://player.example/watch')]);
        expect(requested.where((uri) => uri.host == 'player.example'), [
          Uri.parse('https://player.example/watch'),
        ]);
      },
    );

    test(
      'returns sourceRejected for verification pages without browser retry',
      () async {
        SharedPreferences.setMockInitialValues({});
        var browserFallbackCalls = 0;
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) => handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: options.uri.path == '/turkish-series/'
                    ? '<html><head><title>ShoofLive</title></head></html>'
                    : '<html><title>Just a moment</title></html>',
              ),
            ),
          ),
        );

        final result =
            await ShoofliveService(
              dio: dio,
              browserLoader: (uri) async {
                browserFallbackCalls++;
                return (body: '<main>not used</main>', uri: uri);
              },
            ).resolvePlaybackServers(
              'https://shooflive.vip/episode/challenge/servers/',
            );

        expect(result.status, ShooflivePlaybackStatus.sourceRejected);
        expect(result.servers, isEmpty);
        expect(browserFallbackCalls, 0);
      },
    );

    test(
      'maps HTTP 401/403 Dio failures to rejected source without browser fallback',
      () async {
        for (final statusCode in [401, 403]) {
          SharedPreferences.setMockInitialValues({});
          var browserFallbackCalls = 0;
          final dio = Dio();
          dio.interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                if (options.uri.path == '/turkish-series/') {
                  handler.resolve(
                    Response<String>(
                      requestOptions: options,
                      statusCode: 200,
                      data:
                          '<html><head><title>ShoofLive</title></head></html>',
                    ),
                  );
                  return;
                }
                final response = Response<String>(
                  requestOptions: options,
                  statusCode: statusCode,
                  data: '<html><head><title>ShoofLive</title></head></html>',
                );
                handler.reject(
                  DioException(requestOptions: options, response: response),
                );
              },
            ),
          );

          final result =
              await ShoofliveService(
                dio: dio,
                browserLoader: (uri) async {
                  browserFallbackCalls++;
                  return (body: '<main>not used</main>', uri: uri);
                },
              ).resolvePlaybackServers(
                'https://shooflive.vip/episode/forbidden/servers/',
              );

          expect(
            result.status,
            ShooflivePlaybackStatus.sourceRejected,
            reason: 'HTTP $statusCode is a rejected playback response',
          );
          expect(browserFallbackCalls, 0);
        }
      },
    );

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
                  'shooflive.vip' =>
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

      final resolution = await ShoofliveService(
        dio: dio,
      ).resolvePlaybackServers('https://shooflive.vip/episode/test-1/servers/');
      final streams = resolution.servers;

      expect(resolution.status, ShooflivePlaybackStatus.ready);
      expect(requested.map((uri) => uri.host), [
        'shooflive.vip', // Startup destination check.
        'shooflive.vip', // Episode-page fetch.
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

    test('does not follow an HLS manifest redirect', () async {
      final requestedHosts = <String>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requestedHosts.add(request.uri.host);
            if (request.uri.host == 'shooflive.vip') {
              handler.resolve(
                Response<String>(
                  requestOptions: request,
                  statusCode: 200,
                  data: request.uri.path == '/turkish-series/'
                      ? '<html><head><title>ShoofLive</title></head></html>'
                      : '<iframe src="https://media.example/master.m3u8"></iframe>',
                ),
              );
            } else {
              handler.resolve(
                Response<String>(
                  requestOptions: request,
                  statusCode: 302,
                  headers: Headers.fromMap({
                    'location': ['https://redirected.example/master.m3u8'],
                  }),
                ),
              );
            }
          },
        ),
      );

      final servers = await ShoofliveService(
        dio: dio,
      ).fetchPlaybackServers('https://shooflive.vip/episode/sample/servers/');

      expect(servers, hasLength(1));
      expect(servers.single.url, 'https://media.example/master.m3u8');
      expect(servers.single.qualities, isEmpty);
      expect(requestedHosts, [
        'shooflive.vip',
        'shooflive.vip',
        'media.example',
      ]);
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
              'shooflive.vip' =>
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
        'https://shooflive.vip/episode/test/servers/',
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
              'shooflive.vip' =>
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
      ).fetchPlaybackServers('https://shooflive.vip/episode/demo/servers/');
      expect(servers, hasLength(1));
      expect(
        servers.single.url,
        'https://media.example/master.m3u8?sig=sample',
      );
      expect(servers.single.qualities, {
        '720p': 'https://media.example/720p.m3u8?sig=sample',
      });
      expect(requestedHosts, [
        'shooflive.vip', // Startup destination check.
        'shooflive.vip', // Episode-page fetch.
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
{"name":"MP4","type":"iframe","src":"https://provider.example/mp4","url":"https://shooof.online/play/demo"}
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
        player.src = "https://cdn.example/hls2/05/00009/id_,l,n,h,x,.urlset/master.m3u8?sig=sample";
        file: "http://unsafe.example/video.mp4?token=bad";
        file: "/video/relative.mp4?sig=valid";
      ''', pageUri: Uri.parse('https://cdnplus.org/embed.html?x=1'));

      expect(streams, hasLength(3));
      expect(
        streams.map((stream) => stream.url),
        contains(
          'https://cdn.example/video/master.m3u8?token=a%2Fb&expires=44',
        ),
      );
      expect(
        streams.map((stream) => stream.url),
        contains(
          'https://cdn.example/hls2/05/00009/id_,l,n,h,x,.urlset/master.m3u8?sig=sample',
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
      'keeps upcoming series and explicit announcements, excludes generic trailers',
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
        expect(catalogue, hasLength(2));
        expect(catalogue.first.imageUrl, '$base/wp-content/uploads/cover.webp');
        expect(catalogue.last.isUpcoming, isTrue);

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
          Uri.parse('https://shooflive.vip/series/x'),
        ),
        isTrue,
      );
      expect(
        ShoofliveService.isShoofliveUrl(
          Uri.parse('https://shooflive.watch/series/x'),
        ),
        isTrue,
      );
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

final class _HandshakeFailure implements Exception {
  const _HandshakeFailure();
}
