import 'dart:io';

import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final base = Uri.parse('https://mirror.example/');
  final results = MirrorStreamService.parseSearchResults('''
    <div class="postDiv">
      <a href="/genre/comedy">Comedy</a>
      <a href="/asian-series/boss-dol-mart"><div class="h1">
        مسلسل <span>Boss-dol Mart</span> الموسم الأول
      </div></a>
    </div>
    <div class='postDiv card'>
      <a href='/asian-movies/boss-2025'><div class='h1'>فيلم Boss 2025 مترجم</div></a>
    </div>
    <div class="postDiv">
      <a href="/series/boss"><div class="h1">مسلسل Boss</div></a>
    </div>
    <div class="postDiv">
      <a href="/series/the-doll"><div class="h1">مسلسل The Doll</div></a>
    </div>
    <div class="postDiv">
      <a href="/movies/boss-2024"><div class="h1">فيلم Boss 2024</div></a>
    </div>
    <div class="postDiv">
      <a href="/movies/1917"><div class="h1">فيلم 1917 (2019)</div></a>
    </div>
  ''', base);

  test('finds an Asian series with a title prefix, hyphen and one typo', () {
    const query = 'مسلسل Boss Doll Mart الحلقة 3';
    expect(MirrorStreamService.searchQueries(query), contains('Boss'));
    expect(
      MirrorStreamService.bestSearchMatch(results, query, isSeries: true)?.url,
      'https://mirror.example/asian-series/boss-dol-mart',
    );
  });

  test('matches movies by title and release year in mixed results', () {
    expect(
      MirrorStreamService.bestSearchMatch(
        results,
        'فيلم Boss (2025)',
        isSeries: false,
      )?.url,
      'https://mirror.example/asian-movies/boss-2025',
    );
    expect(
      MirrorStreamService.bestSearchMatch(
        results,
        'Boss 2023',
        isSeries: false,
      ),
      isNull,
    );
  });

  test('rejects an unrelated sole result from a broader search', () {
    final unrelated = results.where(
      (result) => result.url.endsWith('the-doll'),
    );
    expect(
      MirrorStreamService.bestSearchMatch(
        unrelated.toList(),
        'Boss Doll Mart',
        isSeries: true,
      ),
      isNull,
    );
  });

  test('keeps a numeric film title intact', () {
    expect(
      MirrorStreamService.bestSearchMatch(
        results,
        '1917',
        isSeries: false,
      )?.url,
      'https://mirror.example/movies/1917',
    );
  });

  test('selects the correct type in a saved search page', () {
    final html = File(
      'test/fixtures/mirror_search_melania.html',
    ).readAsStringSync();
    final cards = MirrorStreamService.parseSearchResults(html, base);
    expect(
      MirrorStreamService.bestSearchMatch(
        cards,
        'Melania: The Series',
        isSeries: true,
      )?.isSeries,
      isTrue,
    );
    expect(
      MirrorStreamService.bestSearchMatch(
        cards,
        'Melania 2026',
        isSeries: false,
      )?.isSeries,
      isFalse,
    );
  });
}
