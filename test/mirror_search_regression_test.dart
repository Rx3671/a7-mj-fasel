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

  test('extracts type from card data rather than catalog path names', () {
    final cards = MirrorStreamService.parseSearchResults('''
      <div class="postDiv">
        <a href="/genre/comedy">Comedy</a>
        <a href="/new-catalog/entry"><div class="h1">مسلسل New: Story-One</div></a>
      </div>
      <div class="postDiv">
        <a href="/new-catalog/feature"><div class="h1">فيلم New Feature</div></a>
      </div>
      <div class="postDiv">
        <a href="/unknown/animated"><span class="quality">12 حلقة</span>
          <div class="h1">انمي Animated Story</div></a>
      </div>
      <div class="postDiv">
        <a href="/anime/ambiguous"><div class="h1">انمي Unknown Format</div></a>
      </div>
    ''', base);
    expect(cards.map((e) => e.isSeries), [true, false, true, null]);
    expect(cards.first.url, 'https://mirror.example/new-catalog/entry');
  });

  test('reads season links and episode labels from DOM data', () {
    final seasons = MirrorStreamService.parseSeasonLinks('''
      <div class='seasonDiv active' onclick='window.location.href = "/catalog/الموسم-السادس"'>
        <div class='seasonMeta'>
          <span><i class='fa fa-star'></i> 8.1</span>
          <span><i class='fa fa-eye'></i> 264٬922</span>
        </div>
        <div class='title'><span>موسم ٦</span></div>
      </div>
      <div class='seasonDiv'><a href='/catalog/الموسم-الثاني'>
        <div class='seasonMeta'><span><i class='fa fa-eye'></i> 160٬297</span></div>
        <div class='title'>الموسم الثاني</div></a>
      </div>
    ''', base);
    expect(seasons.map((e) => e.number), [6, 2]);
    expect(seasons.map((e) => e.viewCount), [264922, 160297]);
    final episodes = MirrorStreamService.parseEpisodeLinks('''
      <div id='epAll'>
        <a href='/custom/entry'><span>الحلقة ١٢</span></a>
        <a href='/custom/other'>٣</a>
      </div>
      <a href='/episodes/unrelated'>الحلقة 1</a>
    ''', base);
    expect(episodes.map((e) => e.number), [12, 3]);
    expect(episodes.first.url, 'https://mirror.example/custom/entry');
  });

  test('matches title names exactly without similarity scoring', () {
    const query = 'مسلسل Boss Doll Mart الحلقة 3';
    expect(MirrorStreamService.searchQueries(query), contains('Boss'));
    expect(
      MirrorStreamService.bestSearchMatch(results, query, isSeries: true),
      isNull,
    );
  });

  test('matches exact titles containing colon and hyphen punctuation', () {
    final punctuated = [
      const MirrorResult(
        url: 'https://mirror.example/series/boss-doll-mart',
        title: 'مسلسل Boss: Doll-Mart',
        isSeries: true,
      ),
      const MirrorResult(
        url: 'https://mirror.example/series/boss-doll-mart-extra',
        title: 'مسلسل Boss Doll Mart Extra',
        isSeries: true,
      ),
    ];
    expect(
      MirrorStreamService.bestSearchMatch(
        punctuated,
        'مسلسل Boss Doll-Mart',
        isSeries: true,
      )?.url,
      'https://mirror.example/series/boss-doll-mart',
    );
  });

  test('searches for F1 without punctuation or the film subtitle', () {
    const title = 'F1:The Movie';
    const wrong = MirrorResult(
      url: 'https://mirror.example/2024',
      title: 'F1 (2024)',
      isSeries: false,
    );
    const film = MirrorResult(
      url: 'https://mirror.example/2025',
      title: 'F1 (2025)',
      isSeries: false,
    );
    final queries = MirrorStreamService.searchQueries(title);
    expect(queries, containsAll(['F1 The Movie', 'F1']));
    expect(
      MirrorStreamService.bestSearchMatch(
        [wrong, film],
        title,
        isSeries: false,
      ),
      film,
    );
    expect(
      MirrorStreamService.bestSearchMatch([wrong], title, isSeries: false),
      isNull,
    );
  });

  test('handles punctuated titles and titles made entirely of digits', () {
    const drama = MirrorResult(
      url: 'https://mirror.example/series/what-if',
      title: 'مسلسل What If',
      isSeries: true,
    );
    const film = MirrorResult(
      url: 'https://mirror.example/movies/1993',
      title: 'فيلم 1993 (2025)',
      isSeries: false,
    );

    for (final query in ['What-If?!', 'What If!!', 'What If？']) {
      expect(MirrorStreamService.searchQueries(query), contains('What If'));
      expect(
        MirrorStreamService.bestSearchMatch([drama], query, isSeries: true),
        drama,
      );
    }
    expect(MirrorStreamService.searchQueries('1993'), ['1993']);
    expect(
      MirrorStreamService.bestSearchMatch([film], '1993', isSeries: false),
      film,
    );
    expect(
      MirrorStreamService.bestSearchMatch(
        [film],
        '1993 (2024)',
        isSeries: false,
      ),
      isNull,
    );
  });

  test('preserves non-Latin letters and semantic punctuation', () {
    final cards = [
      const MirrorResult(
        url: 'https://mirror.example/one',
        title: '君の名は',
        isSeries: false,
      ),
      const MirrorResult(
        url: 'https://mirror.example/two',
        title: 'A+B',
        isSeries: false,
      ),
    ];
    expect(
      MirrorStreamService.bestSearchMatch(cards, '君の名は', isSeries: false)?.url,
      'https://mirror.example/one',
    );
    expect(
      MirrorStreamService.bestSearchMatch(cards, '天気の子', isSeries: false),
      isNull,
    );
    expect(
      MirrorStreamService.bestSearchMatch(cards, 'A B', isSeries: false),
      isNull,
    );
  });

  test('does not pick a remake by search order', () {
    final cards = [
      const MirrorResult(
        url: 'https://mirror.example/unknown',
        title: 'A Story',
        isSeries: false,
      ),
      const MirrorResult(
        url: 'https://mirror.example/old',
        title: 'A Story 2001',
        isSeries: false,
      ),
      const MirrorResult(
        url: 'https://mirror.example/new',
        title: 'A Story (2025)',
        isSeries: false,
      ),
    ];
    expect(
      MirrorStreamService.bestSearchMatch(cards, 'A Story', isSeries: false),
      isNull,
    );
    expect(
      MirrorStreamService.bestSearchMatch(
        cards,
        'A Story 2025',
        isSeries: false,
      )?.url,
      'https://mirror.example/new',
    );
  });

  test('fails closed without an episode or season ordinal', () async {
    expect(MirrorStreamService.seasonNumberForLabel('عنوان غير مرقم', 5), 0);
    expect(
      await MirrorStreamService().resolveQualities(
        title: 'Unknown Story',
        isSeries: true,
        episodeNumber: 4,
      ),
      isNull,
    );
    expect(
      await MirrorStreamService().resolveQualities(
        title: 'Unknown Story',
        isSeries: true,
        seasonNumber: 3,
      ),
      isNull,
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

  test('extracts numbered seasons from a saved season page', () {
    final html = File(
      'test/fixtures/mirror_seasons_melania.html',
    ).readAsStringSync();
    final seasons = MirrorStreamService.parseSeasonLinks(html, base);
    expect(seasons, isNotEmpty);
    expect(seasons.first.number, 1);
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

  test('keeps an unlabelled anime card and lets the exact title decide', () {
    final cards = MirrorStreamService.parseSearchResults('''
      <div class="postDiv"><a href="/anime/kara-7">
        <div class="h1">انمي Kara no Kyoukai 7 &#8211; Murder Speculation</div></a></div>
    ''', base);
    expect(cards, hasLength(1));
    expect(cards.single.isSeries, isNull);
    expect(
      MirrorStreamService.bestSearchMatch(
        cards,
        'Kara no Kyoukai 7 – Murder Speculation',
        isSeries: false,
      )?.url,
      'https://mirror.example/anime/kara-7',
    );
  });

  test('strips an English Nth Season marker before matching', () {
    const card = MirrorResult(
      url: 'https://mirror.example/anime/returner',
      title: 'انمي Kikansha no Mahou wa Tokubetsu desu 2nd Season',
      isSeries: true,
    );
    expect(
      MirrorStreamService.bestSearchMatch(
        [card],
        'Kikansha no Mahou wa Tokubetsu desu',
        isSeries: true,
      )?.url,
      'https://mirror.example/anime/returner',
    );
  });

  test('folds every apostrophe form', () {
    const card = MirrorResult(
      url: 'https://mirror.example/series/gabby',
      title: 'مسلسل Gabby’s Dollhouse',
      isSeries: true,
    );
    expect(
      MirrorStreamService.bestSearchMatch(
        [card],
        "مسلسل Gabby's Dollhouse",
        isSeries: true,
      )?.url,
      'https://mirror.example/series/gabby',
    );
  });

  test('builds the second search page URL and matches its cards', () {
    final first = MirrorStreamService.searchPageUrl('https://m/?s=From', 1);
    final second = MirrorStreamService.searchPageUrl('https://m/?s=From', 2);
    expect(first, 'https://m/?s=From');
    expect(second, 'https://m/?s=From&paged=2');
    final pageTwo = MirrorStreamService.parseSearchResults('''
      <div class="postDiv"><a href="/seasons/from">
        <div class="h1">مسلسل From</div></a></div>
    ''', base);
    expect(
      MirrorStreamService.bestSearchMatch(pageTwo, 'From', isSeries: true)?.url,
      'https://mirror.example/seasons/from',
    );
  });

  test('tries the card-labelled query before the bare one', () {
    expect(MirrorStreamService.searchQueries('مسلسل From').first, 'مسلسل From');
  });

  test('aliases localized anime to the mirror title', () {
    expect(
      MirrorStreamService.mirrorAliasQueries(
        "A Returner's Magic Should Be Special",
      ),
      contains('Kikansha no Mahou wa Tokubetsu desu'),
    );
    expect(
      MirrorStreamService.mirrorAliasQueries(
        'The Garden of Sinners: A Study in Murder - Part 2',
      ),
      contains('Kara no Kyoukai 7 – Murder Speculation'),
    );
  });
}
