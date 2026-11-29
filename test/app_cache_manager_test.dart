import 'package:fasel_plus/core/utils/app_cache_manager.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SafeCacheInfoRepository', () {
    test('never throws when the cache folder is unavailable', () async {
      // In the test environment `path_provider` has no platform channel, which
      // is exactly the "cannot get a writable folder" case: every operation
      // must degrade to a neutral value instead of raising.
      final repo = SafeCacheInfoRepository();

      expect(await repo.open(), isTrue);
      expect(await repo.exists(), isFalse);
      expect(await repo.getAllObjects(), isEmpty);

      final object = CacheObject(
        'https://example.com/poster.jpg',
        relativePath: 'poster.jpg',
        validTill: DateTime.now().add(const Duration(days: 1)),
      );

      expect((await repo.insert(object)).url, object.url);
      expect(await repo.get(object.url), isNull);
      expect(await repo.delete(1), isPositive);
      expect(await repo.close(), isTrue);
      expect(repo.isPersistent, isFalse);
    });
  });
}
