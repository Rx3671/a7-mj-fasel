import 'package:flutter_test/flutter_test.dart';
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
      final details = await service.fetchSeriesDetails(first.contentUrl);
      expect(details, isNotNull, reason: 'Series HTML did not match parser');
      expect(details!.title, isNotEmpty);
      expect(details.imageUrl, startsWith('https://'));
      for (final episode in details.episodes) {
        expect(episode.watchUrl, contains('/servers/'));
        expect(episode.title, contains('مترجم'));
      }
    },
    skip: !live,
  );
}
