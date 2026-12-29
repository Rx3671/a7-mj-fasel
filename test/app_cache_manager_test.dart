import 'dart:io';

import 'package:fasel_plus/core/utils/app_cache_manager.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'image file cache uses the verified writable fallback, not Temp',
    () async {
      final buildDirectory = Directory('${Directory.current.path}/build');
      await buildDirectory.create(recursive: true);
      final fallback = await buildDirectory.createTemp('image-cache-test-');
      addTearDown(() async {
        if (fallback.path.startsWith(
          '${buildDirectory.path}${Platform.pathSeparator}',
        )) {
          await fallback.delete(recursive: true);
        }
      });

      final cache = WritableCacheFileSystem(
        cacheDirectory: () async => fallback,
      );
      final image = await cache.createFile('poster.webp');
      await image.writeAsBytes(const [1, 2, 3]);

      expect(image.path, contains('${fallback.path}${Platform.pathSeparator}'));
      expect(await image.readAsBytes(), [1, 2, 3]);
    },
  );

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
