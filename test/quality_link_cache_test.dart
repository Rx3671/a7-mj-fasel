import 'package:flutter_test/flutter_test.dart';

import 'package:fasel_plus/services/quality_link_cache.dart';

void main() {
  final cache = QualityLinkCache.instance;

  setUp(() => cache.clear());

  const ep1 = 'show|1|1|aaa';
  const ep3 = 'show|6|3|bbb';

  const linksA = {
    'تلقائي': 'https://cdn/a/master.m3u8',
    '1080p': 'https://cdn/a/1080.m3u8',
    '720p': 'https://cdn/a/720.m3u8',
  };

  test('starts empty', () {
    expect(cache.has(ep1), isFalse);
    expect(cache.forKey(ep1), isNull);
    expect(cache.urlFor(ep1, '1080p'), isNull);
  });

  test('stores and returns the links of one item', () {
    cache.store(ep1, linksA);
    expect(cache.has(ep1), isTrue);
    expect(cache.urlFor(ep1, '1080p'), 'https://cdn/a/1080.m3u8');
    expect(cache.urlFor(ep1, 'تلقائي'), 'https://cdn/a/master.m3u8');
  });

  test('never serves another episode from the cache', () {
    cache.store(ep1, linksA);
    // A different episode must not read season 1's URLs.
    expect(cache.forKey(ep3), isNull);
    expect(cache.urlFor(ep3, '1080p'), isNull);
  });

  test('storing a new item replaces the previous one', () {
    cache.store(ep1, linksA);
    cache.store(ep3, const {'1080p': 'https://cdn/b/1080.m3u8'});
    expect(cache.has(ep1), isFalse);
    expect(cache.urlFor(ep3, '1080p'), 'https://cdn/b/1080.m3u8');
  });

  test('merges a partial resolve of the same item', () {
    cache.store(ep1, linksA);
    cache.store(ep1, const {'360p': 'https://cdn/a/360.m3u8'});
    expect(cache.urlFor(ep1, '1080p'), 'https://cdn/a/1080.m3u8');
    expect(cache.urlFor(ep1, '360p'), 'https://cdn/a/360.m3u8');
  });

  test('retain keeps the named item and clears the rest', () {
    cache.store(ep1, linksA);
    cache.retain(ep3);
    expect(cache.has(ep1), isFalse);
    cache.store(ep3, const {'720p': 'https://cdn/b/720.m3u8'});
    cache.retain(ep3);
    expect(cache.has(ep3), isTrue);
  });

  test('an empty link set is ignored', () {
    cache.store(ep1, linksA);
    cache.store(ep1, const {});
    expect(cache.urlFor(ep1, '1080p'), 'https://cdn/a/1080.m3u8');
  });
}
