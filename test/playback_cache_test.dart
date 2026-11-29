import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/mirror_index_cache.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:fasel_plus/services/playback_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await PlaybackCache.instance.clear();
    await MirrorIndexCache.instance.clear();
  });

  group('PlaybackCache', () {
    const links = {
      'تلقائي': 'https://cdn/a/master.m3u8',
      '1080p': 'https://cdn/a/1080.m3u8',
    };

    test('starts empty', () async {
      expect(await PlaybackCache.instance.get('k'), isNull);
      expect(await PlaybackCache.instance.has('k'), isFalse);
    });

    test('stores and returns the links for a key', () async {
      await PlaybackCache.instance.put('k', links);
      final read = await PlaybackCache.instance.get('k');
      expect(read, isNotNull);
      expect(read!['1080p'], 'https://cdn/a/1080.m3u8');
    });

    test('never returns one episode for another', () async {
      final ep1 = PlaybackCache.keyFor(
        title: 'The Mentalist',
        isSeries: true,
        season: 1,
        episode: 1,
      );
      final ep3 = PlaybackCache.keyFor(
        title: 'The Mentalist',
        isSeries: true,
        season: 6,
        episode: 3,
      );
      expect(ep1, isNot(ep3));

      await PlaybackCache.instance.put(ep1, links);
      expect(await PlaybackCache.instance.get(ep3), isNull);
    });

    test('a movie and a series of the same name do not collide', () {
      expect(
        PlaybackCache.keyFor(title: 'X', isSeries: false),
        isNot(PlaybackCache.keyFor(title: 'X', isSeries: true, season: 1, episode: 1)),
      );
    });

    test('ignores an empty link set', () async {
      await PlaybackCache.instance.put('k', const {});
      expect(await PlaybackCache.instance.get('k'), isNull);
    });

    test('remove and clear drop entries', () async {
      await PlaybackCache.instance.put('a', links);
      await PlaybackCache.instance.put('b', links);
      await PlaybackCache.instance.remove('a');
      expect(await PlaybackCache.instance.has('a'), isFalse);
      expect(await PlaybackCache.instance.has('b'), isTrue);
      await PlaybackCache.instance.clear();
      expect(await PlaybackCache.instance.size(), 0);
    });
  });

  group('MirrorIndexCache', () {
    test('stores the content page of a query', () async {
      await MirrorIndexCache.instance.putContentPage(
        's|the mentalist',
        'https://mirror/seasons/x',
      );
      expect(
        await MirrorIndexCache.instance.contentPage('s|the mentalist'),
        'https://mirror/seasons/x',
      );
      // Case/space insensitive.
      expect(
        await MirrorIndexCache.instance.contentPage('  S|THE   MENTALIST '),
        'https://mirror/seasons/x',
      );
    });

    test('stores an episode list per season and keeps them apart', () async {
      final eps = [
        MirrorEpisodeLink(url: 'https://m/ep1', label: 'الحلقة 1', number: 1),
        MirrorEpisodeLink(url: 'https://m/ep3', label: 'الحلقة 3', number: 3),
      ];
      await MirrorIndexCache.instance.putEpisodes('https://m/seasons/x', 1, eps);

      final read = await MirrorIndexCache.instance.episodes('https://m/seasons/x', 1);
      expect(read, isNotNull);
      expect(read!.map((e) => e.number), [1, 3]);

      // Another season of the same series must not answer.
      expect(
        await MirrorIndexCache.instance.episodes('https://m/seasons/x', 2),
        isNull,
      );
    });

    test('an empty episode list is not stored', () async {
      await MirrorIndexCache.instance.putEpisodes('https://m/seasons/x', 1, const []);
      expect(await MirrorIndexCache.instance.episodes('https://m/seasons/x', 1), isNull);
    });

    test('clear empties every bucket', () async {
      await MirrorIndexCache.instance.putContentPage('q', 'https://m/x');
      await MirrorIndexCache.instance.putEpisodes(
        'https://m/seasons/x',
        1,
        [MirrorEpisodeLink(url: 'https://m/ep1', label: '1', number: 1)],
      );
      await MirrorIndexCache.instance.clear();
      expect(await MirrorIndexCache.instance.contentPage('q'), isNull);
      expect(await MirrorIndexCache.instance.size(), 0);
    });
  });
}
