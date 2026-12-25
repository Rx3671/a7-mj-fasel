import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/services/shooflive_service.dart';

const _sampleWrapper = 'https://shooof.online/play/esref-tek-2026-s01e01';

/// Opt-in live test; the public catalogue and signed streams change regularly.
/// flutter test --no-pub --dart-define=SHOOFLIVE_LIVE=true test/shooflive_live_smoke_test.dart
void main() {
  const live = bool.fromEnvironment('SHOOFLIVE_LIVE');

  test(
    'translated episode resolves to a readable direct HLS manifest',
    () async {
      final service = ShoofliveService();
      await service.initializeSourceOrigin();
      final sourceOrigin = Uri.parse(service.baseUrl);
      expect(sourceOrigin.scheme, 'https');
      expect(
        ShoofliveService.isShoofliveUrl(sourceOrigin),
        isTrue,
        reason:
            'Startup destination must remain in the real Shooflive host family',
      );
      final series = await service.fetchTurkishSeries();
      expect(series, isNotEmpty);
      expect(Uri.parse(series.first.contentUrl).origin, service.baseUrl);
      final transport = Dio(
        BaseOptions(connectTimeout: const Duration(seconds: 8)),
      );
      final poster = await transport.get<List<int>>(
        series.first.imageUrl,
        options: Options(responseType: ResponseType.bytes),
      );
      expect(poster.statusCode, 200);
      expect(poster.data?.length ?? 0, greaterThan(1000));

      final details = await service.fetchSeriesDetails(series.first.contentUrl);
      expect(details, isNotNull);
      expect(details!.episodes, isNotEmpty);
      var streams = const <ShoofliveServer>[];
      for (final episode in details.episodes.take(8)) {
        streams = await service.fetchPlaybackServers(episode.watchUrl);
        if (streams.isNotEmpty) break;
      }
      expect(
        streams,
        isNotEmpty,
        reason: 'No real playable provider discovered',
      );
      final hls = streams.where(
        (item) => Uri.parse(item.url).path.endsWith('.m3u8'),
      );
      expect(hls, isNotEmpty, reason: 'No actual M3U8 extracted');
      final selected = hls.first;
      final uri = Uri.parse(selected.url);
      expect(uri.scheme, 'https');
      final manifest = await transport.get<String>(
        selected.url,
        options: Options(
          responseType: ResponseType.plain,
          headers: selected.headers,
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      expect(manifest.statusCode, 200);
      expect(manifest.data?.trimLeft(), startsWith('#EXTM3U'));
    },
    skip: !live,
  );

  test(
    'exact public wrapper resolves verified HLS and MP4 providers',
    () async {
      // Inject only the local episode handoff; the wrapper and providers are
      // fetched over real HTTPS. Never print or persist signed media URLs.
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 7),
          followRedirects: false,
          responseType: ResponseType.plain,
          validateStatus: (status) => status != null && status < 400,
        ),
      );
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.uri.host == 'shooflive.watch') {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data: '<iframe src="$_sampleWrapper"></iframe>',
                ),
              );
            } else {
              handler.next(options);
            }
          },
        ),
      );
      try {
        final elapsed = Stopwatch()..start();
        Duration? firstPlayable;
        final servers = await ShoofliveService(dio: dio)
            .fetchPlaybackServers(
              'https://shooflive.watch/episode/live-sample/servers/',
              onProgress: (snapshot) {
                if (snapshot.isNotEmpty) firstPlayable ??= elapsed.elapsed;
              },
            )
            .timeout(const Duration(seconds: 55));
        elapsed.stop();
        debugPrint(
          'first_playable_ms=${firstPlayable?.inMilliseconds ?? -1} '
          'full_resolution_ms=${elapsed.elapsedMilliseconds}',
        );
        expect(
          firstPlayable,
          isNotNull,
          reason: 'No progressive playable server',
        );
        final byName = <String, List<ShoofliveServer>>{};
        for (final server in servers) {
          byName.putIfAbsent(server.name.toLowerCase(), () => []).add(server);
        }
        final unverified = <String>[];
        for (final name in [
          'cdnplus',
          'anafast',
          'vidspeed',
          'mp4plus',
          'voe',
          'vk',
        ]) {
          final candidates = byName[name] ?? const <ShoofliveServer>[];
          var verifiedHls = false;
          var verifiedMp4 = false;
          for (final server in candidates) {
            final uri = Uri.tryParse(server.url);
            if (uri == null || uri.scheme != 'https') continue;
            try {
              if (uri.path.toLowerCase().endsWith('.m3u8')) {
                final manifest = await dio.get<String>(
                  server.url,
                  options: Options(
                    responseType: ResponseType.plain,
                    receiveTimeout: const Duration(seconds: 5),
                    headers: server.headers,
                  ),
                );
                verifiedHls |=
                    manifest.statusCode == 200 &&
                    (manifest.data?.trimLeft().startsWith('#EXTM3U') ?? false);
              } else if (uri.path.toLowerCase().endsWith('.mp4')) {
                // Prefer HEAD, which never transfers video data. Some CDNs
                // reject HEAD; a streamed one-byte Range is the safe fallback.
                try {
                  final probe = await dio.head<void>(
                    server.url,
                    options: Options(
                      receiveTimeout: const Duration(seconds: 5),
                      headers: server.headers,
                    ),
                  );
                  verifiedMp4 |=
                      probe.statusCode == 200 &&
                      (probe.headers.value('content-type') ?? '')
                          .toLowerCase()
                          .contains('video/mp4');
                } on DioException {
                  final probe = await dio.get<ResponseBody>(
                    server.url,
                    options: Options(
                      responseType: ResponseType.stream,
                      receiveTimeout: const Duration(seconds: 5),
                      headers: {...server.headers, 'Range': 'bytes=0-0'},
                    ),
                  );
                  final subscription = probe.data?.stream.listen((_) {});
                  await subscription?.cancel();
                  verifiedMp4 |=
                      probe.statusCode == 206 &&
                      (probe.headers.value('content-type') ?? '')
                          .toLowerCase()
                          .contains('video/mp4');
                }
              }
            } on DioException {
              // Remote authorization/availability varies; continue safely.
            }
          }
          // Only verified direct media counts as a positive outcome. No media
          // segments or full MP4 bodies are requested, and no playback is asserted.
          debugPrint('$name: hls=$verifiedHls mp4=$verifiedMp4');
          if (const {'cdnplus', 'anafast', 'vidspeed'}.contains(name) &&
              (!verifiedHls || verifiedMp4)) {
            unverified.add(name);
          }
          if (name == 'mp4plus' && (!verifiedMp4 || verifiedHls)) {
            unverified.add(name);
          }
        }
        if (unverified.isNotEmpty) {
          fail('Direct media unverified: ${unverified.join(', ')}');
        }
      } catch (error) {
        if (error is TestFailure) rethrow;
        fail('Live provider probe failed; no sensitive URLs retained');
      } finally {
        dio.close(force: true);
      }
    },
    skip: !live,
    timeout: const Timeout(Duration(seconds: 70)),
  );
}
