import 'dart:convert';

import 'package:fasel_plus/services/mirror_index_cache.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const key = 'v4|https://mirror.test|s|Example Show';
  const seriesUrl = 'https://mirror.test/series/example';
  final cache = MirrorIndexCache.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'content index accepts and returns only same-origin catalogue URLs',
    () async {
      await cache.putContentPage(key, 'https://mirror.test/series/example');
      expect(
        await cache.contentPage(key),
        'https://mirror.test/series/example',
      );

      await cache.putContentPage(key, 'https://attacker.test/redirect');
      expect(
        await cache.contentPage(key),
        'https://mirror.test/series/example',
      );
      await cache.putContentPage(key, 'javascript:alert(1)');
      expect(
        await cache.contentPage(key),
        'https://mirror.test/series/example',
      );
    },
  );

  test('rejects persisted foreign-origin content page entries', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'mirror_index_search',
      jsonEncode({
        key.toLowerCase(): {
          'url': 'https://other.test/movie',
          'at': DateTime.now().toIso8601String(),
        },
      }),
    );

    expect(await cache.contentPage(key), isNull);
  });

  test(
    'treats future timestamps as stale instead of extending the TTL',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'mirror_index_search',
        jsonEncode({
          key.toLowerCase(): {
            'url': 'https://mirror.test/series/example',
            'at': DateTime.now()
                .add(const Duration(hours: 1))
                .toIso8601String(),
          },
        }),
      );

      expect(await cache.contentPage(key), isNull);
    },
  );

  test('episode index stores only same-origin catalogue links', () async {
    await cache.putEpisodes(seriesUrl, 1, const [
      MirrorEpisodeLink(
        url: 'https://mirror.test/episodes/one',
        label: 'Episode 1',
        number: 1,
      ),
      MirrorEpisodeLink(
        url: 'https://other.test/episodes/two',
        label: 'Episode 2',
        number: 2,
      ),
      MirrorEpisodeLink(
        url: 'javascript:alert(1)',
        label: 'Episode 3',
        number: 3,
      ),
    ]);

    final episodes = await cache.episodes(seriesUrl, 1);
    expect(episodes, hasLength(1));
    expect(episodes!.single.url, 'https://mirror.test/episodes/one');
  });
}
