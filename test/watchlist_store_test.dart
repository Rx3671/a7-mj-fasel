import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/watchlist_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await WatchlistStore.clear();
  });

  const url = 'https://x/title/1';

  test('starts empty', () async {
    expect(await WatchlistStore.contains(url), isFalse);
    expect(await WatchlistStore.all(), isEmpty);
  });

  test('add then contains', () async {
    await WatchlistStore.add(contentUrl: url, title: 'فيلم');
    expect(await WatchlistStore.contains(url), isTrue);
    expect((await WatchlistStore.all()).single.title, 'فيلم');
  });

  test('keeps the link and the poster for "قائمتي"', () async {
    const poster = 'https://cdn.example/poster.jpg';
    await WatchlistStore.add(
      contentUrl: url,
      title: 'مسلسل',
      imageUrl: poster,
      type: 'tv',
      section: 'series',
    );

    final saved = (await WatchlistStore.all()).single;
    // The link is what reopens the series/film from the list.
    expect(saved.contentUrl, url);
    // The poster is what the list shows.
    expect(saved.imageUrl, poster);
    // Type/section drive the films-vs-series split in the list screen.
    expect(saved.dataType, 'tv');
    expect(saved.dataSection, 'series');
  });

  test('a cached poster path replaces the url, the link stays', () async {
    const poster = 'https://cdn.example/poster.jpg';
    const cached = '/tmp/posters/abc.jpg';
    await WatchlistStore.add(
      contentUrl: url,
      title: 'فيلم',
      imageUrl: poster,
      posterPath: cached,
    );

    final saved = (await WatchlistStore.all()).single;
    expect(saved.imageUrl, cached);
    expect(saved.contentUrl, url);
  });

  test('setPoster updates an existing entry only', () async {
    const cached = '/tmp/posters/x.jpg';
    await WatchlistStore.setPoster(url, cached);
    expect(await WatchlistStore.all(), isEmpty, reason: 'no entry to update');

    await WatchlistStore.add(contentUrl: url, title: 'فيلم');
    await WatchlistStore.setPoster(url, cached);
    expect((await WatchlistStore.all()).single.imageUrl, cached);
  });

  test('adding the same url twice does not duplicate', () async {
    await WatchlistStore.add(contentUrl: url, title: 'أ');
    await WatchlistStore.add(contentUrl: url, title: 'ب');
    expect(await WatchlistStore.all(), hasLength(1));
    expect((await WatchlistStore.all()).single.title, 'ب');
  });

  test('toggle flips the state', () async {
    expect(await WatchlistStore.toggle(contentUrl: url, title: 'أ'), isTrue);
    expect(await WatchlistStore.contains(url), isTrue);
    expect(await WatchlistStore.toggle(contentUrl: url, title: 'أ'), isFalse);
    expect(await WatchlistStore.contains(url), isFalse);
  });

  test('remove deletes the entry', () async {
    await WatchlistStore.add(contentUrl: url, title: 'أ');
    await WatchlistStore.remove(url);
    expect(await WatchlistStore.all(), isEmpty);
  });

  test('a cached poster path wins over the remote url', () async {
    await WatchlistStore.add(
      contentUrl: url,
      title: 'أ',
      imageUrl: 'https://remote/p.jpg',
    );
    await WatchlistStore.setPoster(url, '/local/p.jpg');
    expect((await WatchlistStore.all()).single.imageUrl, '/local/p.jpg');
  });

  test('ids exposes every saved url', () async {
    await WatchlistStore.add(contentUrl: url, title: 'أ');
    await WatchlistStore.add(contentUrl: 'https://x/title/2', title: 'ب');
    expect(await WatchlistStore.ids(), {url, 'https://x/title/2'});
  });

  test('cloud restore does not roll back an entry saved later', () async {
    await WatchlistStore.add(contentUrl: url, title: 'أحدث');
    final older = DateTime.now()
        .subtract(const Duration(minutes: 5))
        .toIso8601String();
    await WatchlistStore.restore({
      'url': url,
      'title': 'أقدم',
      'image': '',
      'poster': '',
      'at': older,
    });
    expect((await WatchlistStore.all()).single.title, 'أحدث');
  });

  test(
    'cloud restore replaces an older entry and keeps the cached poster',
    () async {
      await WatchlistStore.add(
        contentUrl: url,
        title: 'قديم',
        imageUrl: 'https://remote/p.jpg',
      );
      await WatchlistStore.setPoster(url, '/local/p.jpg');
      final newer = DateTime.now()
          .add(const Duration(minutes: 1))
          .toIso8601String();
      await WatchlistStore.restore({
        'url': url,
        'title': 'جديد',
        'image': 'https://remote/new.jpg',
        'poster': '',
        'at': newer,
      });
      final entry = (await WatchlistStore.all()).single;
      expect(entry.title, 'جديد');
      // The device keeps its cached file instead of losing it to an empty field.
      expect(entry.imageUrl, '/local/p.jpg');
    },
  );
}
