import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const base = 'https://mirror.example/catalog/';

  test('extracts episode links from data attributes and onclick forms', () {
    final episodes = MirrorStreamService.parseEpisodeLinks('''
      <div id="epAll">
        <button data-url="../episode-3">الحلقة ٣</button>
        <div onclick="window.location.assign('/episode-4')">الحلقة ٤</div>
        <a data-href="/episode-5">الحلقة ٥</a>
      </div>
    ''', Uri.parse(base));

    expect(episodes.map((item) => item.number), [3, 4, 5]);
    expect(episodes.first.url, 'https://mirror.example/episode-3');
  });

  test('ignores empty URL attributes when a fallback URL is present', () {
    final episodes = MirrorStreamService.parseEpisodeLinks('''
      <div id="epAll">
        <a href="" data-url="/episode-8">الحلقة ٨</a>
      </div>
    ''', Uri.parse(base));

    expect(episodes, hasLength(1));
    expect(episodes.single.url, 'https://mirror.example/episode-8');
    expect(episodes.single.number, 8);
  });

  test('extracts season links from data attributes and location.assign', () {
    final seasons = MirrorStreamService.parseSeasonLinks('''
      <div data-season="2" data-href="/season-2"><span class="title">الموسم ٢</span></div>
      <div class="seasonDiv" onclick="window.location.assign('/season-3')">
        <span class="title">الموسم الثالث</span>
      </div>
    ''', Uri.parse(base));

    expect(seasons.map((item) => item.number), [2, 3]);
  });
}
