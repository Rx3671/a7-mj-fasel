import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/title_watch_redirect_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TitleWatchRedirectResolver', () {
    final seasons = [
      Season(id: 'season-1', name: 'الموسم الأول'),
      Season(id: 'season-2', name: 'الموسم الثاني'),
    ];

    test('maps a requested season ordinal to its provider season ID', () {
      expect(
        TitleWatchRedirectResolver.seasonIdFor(
          seasons: seasons,
          titleUri: Uri.parse('https://fasel.example/title/series'),
          seasonHint: 2,
        ),
        'season-2',
      );
    });

    test('an explicit season_id takes precedence over an ordinal hint', () {
      expect(
        TitleWatchRedirectResolver.seasonIdFor(
          seasons: seasons,
          titleUri: Uri.parse(
            'https://fasel.example/title/series?season_id=season-1',
          ),
          seasonHint: 2,
        ),
        'season-1',
      );
    });

    test('matches episode_id exactly instead of matching an ID substring', () {
      final episodes = [
        Episode(title: 'الحلقة 112', watchUrl: '/watch/series?episode_id=112'),
        Episode(title: 'الحلقة 12', watchUrl: '/watch/series?episode_id=12'),
      ];

      final selected = TitleWatchRedirectResolver.selectEpisode(
        episodes: episodes,
        requestedEpisodeId: '12',
      );

      expect(selected, same(episodes[1]));
    });

    test(
      'does not fall back to the first episode for a missing explicit ID',
      () {
        final episodes = [
          Episode(title: 'الحلقة 1', watchUrl: '/watch/series?episode_id=101'),
          Episode(title: 'الحلقة 2', watchUrl: '/watch/series?episode_id=102'),
        ];

        expect(
          TitleWatchRedirectResolver.selectEpisode(
            episodes: episodes,
            requestedEpisodeId: '999',
          ),
          isNull,
        );
      },
    );

    test('an unmatched episode ordinal also fails closed', () {
      final episodes = [
        Episode(title: 'الحلقة 1', watchUrl: '/watch/series?episode_id=101'),
      ];

      expect(
        TitleWatchRedirectResolver.selectEpisode(
          episodes: episodes,
          episodeHint: 2,
        ),
        isNull,
      );
    });
  });
}
