import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as parser;

import 'package:fasel_plus/core/utils/html_parser.dart';

/// Regression: cards in "latest episodes" rows carry no remove button, so the
/// site's `data-type` is absent and the card used to arrive with a null type —
/// the player then treated an episode as a film and the mirror searched the
/// wrong catalogue, returning no stream.
void main() {
  String card(String href) =>
      '''
    <div class="post-div">
      <a href="$href">
        <div class="image-background" style="background-image:url('https://cdn/x.jpg')"></div>
        <div class="post-title">Episode</div>
      </a>
    </div>
  ''';

  test('a watch URL with episode_id is typed as a series', () {
    final doc = parser.parse(
      card('/watch/15115?season_id=15077&episode_id=15079'),
    );
    final movies = HtmlParser.parseMovies(doc);
    expect(movies, hasLength(1));
    expect(movies.first.dataType, 'series');
  });

  test('a movie watch URL alone is not classified as an episode', () {
    final movies = HtmlParser.parseMovies(
      parser.parse(card('/watch/123?playback=456')),
    );
    expect(movies.single.dataType, isNull);
  });

  test(
    'episode metadata on a weekly card is retained without remove button',
    () {
      final doc = parser.parse('''
      <div class="post-div" data-type="anime" data-episode="الموسم ٢ – الحلقة ٧">
        <a href="/watch/15115?season_id=15077&amp;episode_id=15079">
          <img src="https://cdn.example/poster.jpg">
          <div class="post-title">A: New-Day</div>
        </a>
      </div>
    ''');
      final movie = HtmlParser.parseMovies(doc).single;
      expect(movie.dataType, 'anime');
      expect(movie.dataEpisode, 'الموسم ٢ – الحلقة ٧');
      expect(movie.contentUrl, contains('episode_id=15079'));
    },
  );

  test('visible episode label identifies a weekly card with an opaque URL', () {
    final doc = parser.parse('''
      <div class="post-div">
        <a href="/watch/15115?playback=299">
          <img src="https://cdn.example/poster.jpg">
          <div class="post-title">A: New-Day</div>
          <div class="episode-title">الموسم 3 - الحلقة 11</div>
        </a>
      </div>
    ''');
    final movie = HtmlParser.parseMovies(doc).single;
    expect(movie.dataType, 'series');
    expect(movie.dataEpisode, 'الموسم 3 - الحلقة 11');
  });

  test('a plain title page stays untyped', () {
    final doc = parser.parse(card('/movie/spider-man-brand-new-day'));
    final movies = HtmlParser.parseMovies(doc);
    expect(movies, hasLength(1));
    expect(movies.first.dataType, isNull);
  });

  test('an explicit data-type from the site wins', () {
    final doc = parser.parse('''
      <div class="post-div">
        <a href="/watch/9?episode_id=1">
          <div class="image-background" style="background-image:url('https://cdn/x.jpg')"></div>
          <div class="post-title">Ep</div>
        </a>
        <div class="remove-button" data-type="movie" data-title="T"></div>
      </div>
    ''');
    final movies = HtmlParser.parseMovies(doc);
    expect(movies.first.dataType, 'movie');
  });
}
