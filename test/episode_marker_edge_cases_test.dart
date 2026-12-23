import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseEpisodeMarkers number edge cases', () {
    test('reads ASCII and Arabic-Indic digits', () {
      final ascii = MirrorStreamService.parseEpisodeMarkers(
        'الموسم 12 - الحلقة 105',
        defaultSeason: 12,
      );
      expect(ascii.season, 12);
      expect(ascii.episode, 105);

      final arabicIndic = MirrorStreamService.parseEpisodeMarkers(
        'الموسم ١٢ – الحلقة ١٠٥',
        defaultSeason: 12,
      );
      expect(arabicIndic.season, 12);
      expect(arabicIndic.episode, 105);
    });

    test('accepts spaces, hyphen, en dash, and slug separators', () {
      for (final title in [
        'الموسم 2 الحلقة 7',
        'الموسم-2-الحلقة-7',
        'الموسم–2–الحلقة–7',
      ]) {
        final markers = MirrorStreamService.parseEpisodeMarkers(title);
        expect(markers.season, 2, reason: title);
        expect(markers.episode, 7, reason: title);
      }
    });

    test('accepts Persian digits and uncommon separators', () {
      final persian = MirrorStreamService.parseEpisodeMarkers(
        'الموسم ۲ : الحلقة.۵',
      );
      expect(persian.season, 2);
      expect(persian.episode, 5);

      final emDash = MirrorStreamService.parseEpisodeMarkers('الحلقة—٣');
      expect(emDash.episode, 3);
    });

    test('reads compact English season and episode markers', () {
      final markers = MirrorStreamService.parseEpisodeMarkers('Show S02E05');
      expect(markers.season, 2);
      expect(markers.episode, 5);
    });

    test('combines written Arabic ordinals', () {
      expect(
        MirrorStreamService.parseEpisodeMarkers('الحلقة الحادية عشرة').episode,
        11,
      );
      expect(
        MirrorStreamService.parseEpisodeMarkers('الموسم الحادي عشر').season,
        11,
      );
      expect(
        MirrorStreamService.parseEpisodeMarkers('الحلقة الثالثة').episode,
        3,
      );
    });

    test('uses default season only when no numeric season is present', () {
      final markers = MirrorStreamService.parseEpisodeMarkers(
        'الحلقة 9',
        defaultSeason: 4,
      );
      expect(markers.season, 4);
      expect(markers.episode, 9);
    });

    test('does not treat unrelated numbers as episode markers', () {
      final markers = MirrorStreamService.parseEpisodeMarkers(
        'فيلم 1917 إصدار 2019',
      );
      expect(markers.season, isNull);
      expect(markers.episode, isNull);
    });

    test('returns null for missing marker and parses written ordinals', () {
      expect(
        MirrorStreamService.parseEpisodeMarkers('عنوان بلا علامات').episode,
        isNull,
      );
      expect(
        MirrorStreamService.parseEpisodeMarkers('الحلقة الثالثة').episode,
        3,
      );
    });
  });

  group('season label number edge cases', () {
    test('reads multi-digit ASCII and Arabic-Indic seasons', () {
      expect(MirrorStreamService.seasonNumberForLabel('الموسم 12', 0), 12);
      expect(MirrorStreamService.seasonNumberForLabel('الموسم ١٢', 0), 12);
    });

    test('does not invent a number for an unnumbered season', () {
      expect(MirrorStreamService.seasonNumberForLabel('الموسم', 99), 0);
    });

    test('prefers the season marker over unrelated title digits', () {
      expect(
        MirrorStreamService.seasonNumberForLabel('100 عام - الموسم 2', 0),
        2,
      );
      expect(
        MirrorStreamService.seasonNumberForLabel('The 100 - Season 3', 0),
        3,
      );
    });
  });
}
