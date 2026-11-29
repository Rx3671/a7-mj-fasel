import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/core/utils/html_parser.dart';
import 'package:fasel_plus/core/widgets/shared_movie_card.dart';
import 'package:fasel_plus/services/base_service.dart';

void main() {
  group('HtmlParser Tests', () {
    test('extractIdFromUrl should extract ID from query parameters', () {
      expect(HtmlParser.extractIdFromUrl('https://example.com/?p=12345'), '12345');
      expect(HtmlParser.extractIdFromUrl('https://example.com/watch?p=6789&ref=home'), '6789');
    });

    test('extractIdFromUrl should extract ID from path segments', () {
      expect(HtmlParser.extractIdFromUrl('https://example.com/episodes/98765'), '98765');
      expect(HtmlParser.extractIdFromUrl('https://example.com/movie/112233/'), '112233');
    });

    test('extractIdFromUrl should return null for invalid URLs', () {
      expect(HtmlParser.extractIdFromUrl(''), null);
      expect(HtmlParser.extractIdFromUrl('https://example.com/no-id-here'), null);
    });
  });

  group('SharedMovieCard Title Cleaning Tests', () {
    test('cleanSeriesTitle should remove season and episode suffix in Arabic', () {
      expect(
        SharedMovieCard.cleanSeriesTitle('صراع العروش - الموسم 2 - الحلقة 5'),
        'صراع العروش',
      );
      expect(
        SharedMovieCard.cleanSeriesTitle('بريكنج باد - الموسم 5'),
        'بريكنج باد',
      );
    });

    test('cleanSeriesTitle should remove season suffix in English', () {
      expect(
        SharedMovieCard.cleanSeriesTitle('Game of Thrones - Season 2 - Episode 5'),
        'Game of Thrones',
      );
      expect(
        SharedMovieCard.cleanSeriesTitle('Breaking Bad - Season 5'),
        'Breaking Bad',
      );
    });

    test('cleanSeriesTitle should keep title if no suffix is found', () {
      expect(
        SharedMovieCard.cleanSeriesTitle('The Dark Knight'),
        'The Dark Knight',
      );
    });
  });

  group('Configuration Tests', () {
    test('BaseService.baseUrl should resolve to default value', () {
      expect(BaseService.baseUrl, 'https://www.faselplus.ac');
    });
  });
}
