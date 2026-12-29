import 'dart:io';

import 'package:fasel_plus/core/utils/app_paths.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('writableBase skips a candidate that fails a file-write probe', () async {
    final root = Directory(
      '${Directory.current.path}${Platform.pathSeparator}build'
      '${Platform.pathSeparator}app-paths-test-${DateTime.now().microsecondsSinceEpoch}',
    );
    await root.create(recursive: true);
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    final blockingFile = File(
      '${root.path}${Platform.pathSeparator}not-a-directory',
    );
    await blockingFile.writeAsString('occupied');
    final writable = Directory('${root.path}${Platform.pathSeparator}writable');

    final selected = await AppPaths.writableBase(
      candidates: [
        () async => Directory(blockingFile.path),
        () async => writable,
      ],
    );

    expect(selected.path, writable.path);
    expect(await writable.exists(), isTrue);
    expect(
      await writable
          .list()
          .where((entry) => entry.path.contains('.mjtv-write-probe-'))
          .isEmpty,
      isTrue,
    );
  });
}
