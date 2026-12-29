import 'package:dio/dio.dart';
import 'package:fasel_plus/features/player/source_player_fallback.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Opt-in check of a real, currently playable FaselHD HLS manifest using the
/// same resolver and request-header builder as the app. It never fetches media
/// segments and never prints signed URLs, player tokens, or response bodies.
///
/// Example (values are supplied by the tester; no account credentials):
/// flutter test --no-pub \
///   --dart-define=FHD_PLAYBACK_SMOKE=true \
///   --dart-define=FHD_TITLE='Harry Potter' \
///   --dart-define=FHD_SERIES=true \
///   --dart-define=FHD_SEASON=1 \
///   --dart-define=FHD_EPISODE=1 \
///   test/fasel_media_live_smoke_test.dart
void main() {
  const enabled = bool.fromEnvironment('FHD_PLAYBACK_SMOKE');
  const originSmoke = bool.fromEnvironment('MIRROR_ORIGIN_SMOKE');

  test(
    'live FaselHD startup probe resolves a current HTTPS source origin',
    () async {
      SharedPreferences.setMockInitialValues({});
      final mirror = MirrorStreamService();
      expect(await mirror.initializeSourceOrigin(), isTrue);
      final origin = Uri.parse(mirror.baseUrl);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('mirror_resolved_base'), mirror.baseUrl);
      expect(origin.scheme, 'https');
      expect(origin.host, isNotEmpty);
      expect(origin.userInfo, isEmpty);
    },
    skip: !originSmoke,
    timeout: const Timeout(Duration(seconds: 45)),
  );
  const title = String.fromEnvironment('FHD_TITLE');
  const isSeries = bool.fromEnvironment('FHD_SERIES');
  const season = int.fromEnvironment('FHD_SEASON', defaultValue: 1);
  const episode = int.fromEnvironment('FHD_EPISODE', defaultValue: 1);

  test(
    'live FaselHD resolver returns an HLS playlist with app request headers',
    () async {
      expect(title.trim(), isNotEmpty, reason: 'Supply FHD_TITLE at runtime');
      final mirror = MirrorStreamService();
      final qualities = await mirror.resolveQualities(
        title: title,
        isSeries: isSeries,
        seasonNumber: isSeries ? season : null,
        episodeNumber: isSeries ? episode : null,
      );
      expect(qualities, isNotNull, reason: 'Source did not resolve qualities');

      final candidates = qualities!.entries
          .where(
            (entry) => !entry.key.startsWith('_') && entry.value.isNotEmpty,
          )
          .toList();
      expect(
        candidates,
        isNotEmpty,
        reason: 'Source returned no playable link',
      );
      // The app starts from the master/Auto playlist, so probe that exact link
      // before testing any quality-specific variant.
      final selected = candidates.firstWhere(
        (entry) => entry.key.toLowerCase() == 'auto' || entry.key == 'تلقائي',
        orElse: () => candidates.first,
      );
      final sourceReference = qualities['_official_master'] ?? selected.value;
      final playerPage = await mirror.mintPageFor(sourceReference);
      expect(playerPage, isNotNull, reason: 'Missing player-page provenance');
      expect(
        trustedSourcePlayerPage(playerPage, mirrorBaseUrl: mirror.baseUrl),
        playerPage,
        reason: 'Resolved player page is not a safe same-host fallback',
      );

      final headers = await mirror.streamRequestHeaders(
        Uri.parse(playerPage!),
        referer: playerPage,
      );
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 12),
          followRedirects: true,
          maxRedirects: 5,
          responseType: ResponseType.plain,
          validateStatus: (status) => status != null,
          headers: headers,
        ),
      );
      try {
        // Read only the short HLS manifest; do not request any .ts media segment.
        final browserAgent =
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
            'AppleWebKit/537.36 (KHTML, like Gecko) '
            'Chrome/159.0.0.0 Safari/537.36';
        final browserHeaders = Map<String, String>.from(headers)
          ..['user-agent'] = browserAgent;
        final noFetchMetadata = Map<String, String>.from(browserHeaders)
          ..removeWhere((key, _) => key.startsWith('sec-fetch-'));
        final noOrigin = Map<String, String>.from(browserHeaders)
          ..remove('origin');
        final noReferer = Map<String, String>.from(browserHeaders)
          ..remove('referer');
        final playerPathReferer = Map<String, String>.from(browserHeaders)
          ..['referer'] = '${Uri.parse(playerPage).origin}/video_player';
        final profiles = <String, Map<String, String>>{
          'app': headers,
          'browser-ua': browserHeaders,
          'no-fetch-metadata': noFetchMetadata,
          'no-origin': noOrigin,
          'no-referer': noReferer,
          'player-path-referer': playerPathReferer,
        };
        Response<String>? response;
        String? acceptedProfile;
        for (final profile in profiles.entries) {
          final candidate = await dio.get<String>(
            selected.value,
            options: Options(headers: profile.value),
          );
          if (candidate.statusCode == 200 &&
              candidate.data?.trimLeft().startsWith('#EXTM3U') == true) {
            response = candidate;
            acceptedProfile = profile.key;
            break;
          }
        }
        expect(
          response?.statusCode,
          200,
          reason: 'The source CDN rejected all safe request-header variants',
        );
        // Profile name only; never include signed URL or token in output.
        // ignore: avoid_print
        print('accepted request profile: $acceptedProfile');
        expect(
          response?.data?.trimLeft().startsWith('#EXTM3U'),
          isTrue,
          reason: 'The source did not return an HLS playlist',
        );
      } finally {
        dio.close(force: true);
      }
    },
    skip: !enabled,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
