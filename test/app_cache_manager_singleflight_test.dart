import 'dart:async';
import 'dart:io';

import 'package:fasel_plus/core/utils/app_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'concurrent index operations wait for one repository initialization',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'fasel-cache-test-',
      );
      final ready = Completer<Directory>();
      var directoryRequests = 0;
      final repo = SafeCacheInfoRepository(
        cacheDirectory: () {
          directoryRequests++;
          return ready.future;
        },
      );
      addTearDown(() async {
        await repo.close();
        await directory.delete(recursive: true);
      });

      var completed = 0;
      final operations = <Future<Object?>>[
        repo.open().then((value) {
          completed++;
          return value;
        }),
        repo.exists().then((value) {
          completed++;
          return value;
        }),
        repo.get('missing').then((value) {
          completed++;
          return value;
        }),
        repo.getAllObjects().then((value) {
          completed++;
          return value;
        }),
      ];

      await Future<void>.delayed(Duration.zero);
      expect(directoryRequests, 1);
      expect(completed, 0, reason: 'callers must not see a premature fallback');

      ready.complete(directory);
      final results = await Future.wait(operations);
      expect(results[0], isTrue);
      expect(results[2], isNull);
      expect(results[3], isEmpty);
      expect(completed, 4);
      expect(directoryRequests, 1);
      expect(repo.isPersistent, isTrue);
    },
  );

  test(
    'concurrent initialization failure gives every caller a fallback',
    () async {
      final ready = Completer<Directory>();
      var directoryRequests = 0;
      final repo = SafeCacheInfoRepository(
        cacheDirectory: () {
          directoryRequests++;
          return ready.future;
        },
      );

      final opens = [repo.open(), repo.open()];
      final exists = repo.exists();
      await Future<void>.delayed(Duration.zero);
      expect(directoryRequests, 1);

      ready.completeError(const FileSystemException('cache unavailable'));
      expect(await Future.wait(opens), [true, true]);
      expect(await exists, isFalse);
      expect(repo.isPersistent, isFalse);
      expect(await repo.open(), isTrue);
      expect(directoryRequests, 1);
    },
  );
}
