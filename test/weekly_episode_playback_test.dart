import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/utils/html_parser.dart';
import 'package:fasel_plus/core/widgets/shared_movie_card.dart';
import 'package:fasel_plus/services/fasel_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;

class _NoNetworkService implements FaselService {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Route construction must not access the service');
}

void main() {
  test('weekly card preserves raw season/episode title into player', () {
    final movie = Movie(
      title: 'مسلسل New: Day-Shift – الموسم ٣ – الحلقة ٧',
      imageUrl: 'https://cdn.example/poster.jpg',
      contentUrl: '/watch/9182?episode_id=4981&season_id=1047',
      dataType: 'series',
    );
    final page = SharedMovieCard.playerFor(
      movie: movie,
      service: _NoNetworkService(),
    );
    expect(page.title, movie.title);
    expect(page.watchUrl, movie.contentUrl);
    expect(page.season, 3);
    expect(page.episode, 7);
    expect(page.fallbackMovie, same(movie));
  });

  test('parsed latest card passes independent episode metadata to player', () {
    final movie = HtmlParser.parseMovies(
      html.parse('''
      <div class="post-div" data-type="shows" data-episode="الموسم 2 - الحلقة 9">
        <a href="/watch/312?episode_id=914&amp;season_id=818">
          <img src="https://cdn.example/poster.jpg">
          <div class="post-title">A: New-Program</div>
        </a>
      </div>
    '''),
    ).single;
    final page = SharedMovieCard.playerFor(
      movie: movie,
      service: _NoNetworkService(),
    );
    expect(page.subtitle, 'الموسم 2 - الحلقة 9');
    expect(page.title, 'A: New-Program');
    expect(page.dataType, 'shows');
    expect(page.season, 2);
    expect(page.episode, 9);
  });

  test('provider record IDs are not assumed to be episode ordinals', () {
    final page = SharedMovieCard.playerFor(
      movie: Movie(
        title: 'New: Day-Shift',
        imageUrl: '',
        contentUrl: '/watch/9182?episode_id=4981&season_id=1047',
        dataType: 'series',
      ),
      service: _NoNetworkService(),
    );
    expect(page.season, isNull);
    expect(page.episode, isNull);
  });
}
