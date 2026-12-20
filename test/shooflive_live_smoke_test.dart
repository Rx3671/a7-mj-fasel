import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/services/shooflive_service.dart';

/// Opt-in live test; the public catalogue and signed streams change regularly.
/// flutter test --no-pub --dart-define=SHOOFLIVE_LIVE=true test/shooflive_live_smoke_test.dart
void main() {
  const live = bool.fromEnvironment('SHOOFLIVE_LIVE');

  test(
    'translated episode resolves to a readable direct HLS manifest',
    () async {
      final service = ShoofliveService();
      final series = await service.fetchTurkishSeries();
      expect(series, isNotEmpty);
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
}
