import 'package:fasel_plus/features/player/episode_display_label.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('numbers win over the next-episode wording', () {
    expect(
      episodeDisplayLine(
        season: 2,
        episode: 7,
        isAutoNext: true,
        subtitle: 'الحلقة التالية',
      ),
      'الموسم 2 • الحلقة 7',
    );
    expect(
      episodeDisplayLine(season: null, episode: 7, isAutoNext: true),
      'الحلقة 7',
    );
  });

  test('only an unknown number falls back to the next-episode label', () {
    expect(
      episodeDisplayLine(
        season: null,
        episode: null,
        isAutoNext: true,
        subtitle: 'الحلقة التالية',
      ),
      'الحلقة التالية',
    );
    expect(
      episodeDisplayLine(
        season: 3,
        episode: null,
        subtitle: 'الحلقة التالية',
      ),
      'الموسم 3 • الحلقة التالية',
    );
  });

  test('no numbers and no next wording returns null', () {
    expect(
      episodeDisplayLine(season: null, episode: null, subtitle: 'something'),
      isNull,
    );
  });
}
