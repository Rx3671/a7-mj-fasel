import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/features/player/shooflive_player_page.dart';
import 'package:fasel_plus/services/shooflive_service.dart';

/// Opt-in network smoke test. Run with:
/// flutter test --dart-define=SHOOFLIVE_LIVE=true test/shooflive_live_smoke_test.dart
///
/// Kept separate from deterministic tests because the public site may be
/// unreachable from CI, and its catalogue changes independently of the app.
void main() {
  const live = bool.fromEnvironment('SHOOFLIVE_LIVE');

  test(
    'category, series metadata, poster and translated episode resolve',
    () async {
      final service = ShoofliveService();
      final series = await service.fetchTurkishSeries();
      expect(
        series,
        isNotEmpty,
        reason: 'Category response has no usable cards',
      );
      final first = series.first;
      expect(first.imageUrl, startsWith('https://'));
      final transport = Dio(
        BaseOptions(connectTimeout: const Duration(seconds: 8)),
      );
      final poster = await transport.get<List<int>>(
        first.imageUrl,
        options: Options(responseType: ResponseType.bytes),
      );
      expect(poster.statusCode, 200);
      expect(poster.data?.length ?? 0, greaterThan(1000));

      final details = await service.fetchSeriesDetails(first.contentUrl);
      expect(details, isNotNull, reason: 'Series HTML did not match parser');
      expect(details!.title, isNotEmpty);
      expect(details.imageUrl, startsWith('https://'));
      expect(details.episodes, isNotEmpty, reason: 'No translated episode');
      final episode = details.episodes.first;
      expect(episode.watchUrl, contains('/servers/'));
      expect(episode.title, contains('مترجم'));
      final servers = await transport.get<String>(
        episode.watchUrl,
        options: Options(responseType: ResponseType.plain),
      );
      expect(servers.statusCode, 200);
      final frame = html_parser
          .parse(servers.data)
          .querySelector('iframe[src]');
      final frameUri = Uri.tryParse(frame?.attributes['src'] ?? '');
      expect(frameUri, isNotNull, reason: 'No embedded playback frame');
      expect(
        ShooflivePlayerPage.allowsNavigation(
          frameUri,
          episodeUri: Uri.parse(episode.watchUrl),
          isMainFrame: false,
        ),
        isTrue,
      );
    },
    skip: !live,
  );
}
