import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/features/details/first_episode_selection.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('firstEpisodeSelection', () {
    test(
      'keeps first season and episode identity with playable episode list',
      () {
        final episodes = [
          Episode(title: 'الحلقة 1', watchUrl: '/watch/show?episode_id=101'),
          Episode(title: 'الحلقة 2', watchUrl: '/watch/show?episode_id=102'),
        ];

        final selection = firstEpisodeSelection(
          seasons: [Season(id: '12', name: 'الموسم 1')],
          episodes: episodes,
        );

        expect(selection?.episode, same(episodes.first));
        expect(selection?.seasonNumber, 1);
        expect(selection?.episodeNumber, 1);
      },
    );

    test('uses first-item ordinals when labels omit numbers', () {
      final episode = Episode(title: 'حلقة خاصة', watchUrl: '/watch/show/101');

      final selection = firstEpisodeSelection(
        seasons: [Season(id: '12', name: 'موسم خاص')],
        episodes: [episode],
      );

      expect(selection?.seasonNumber, 1);
      expect(selection?.episodeNumber, 1);
    });

    test('returns no selection without seasons or episodes', () {
      expect(firstEpisodeSelection(seasons: [], episodes: const []), isNull);
      expect(
        firstEpisodeSelection(
          seasons: [Season(id: '12', name: 'الموسم 1')],
          episodes: const [],
        ),
        isNull,
      );
    });
  });
}
