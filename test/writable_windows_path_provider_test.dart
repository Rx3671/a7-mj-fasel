import 'dart:io';

import 'package:fasel_plus/core/utils/writable_windows_path_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider({
    required this.support,
    required this.cache,
    required this.temporary,
  });

  final Future<String?> Function() support;
  final Future<String?> Function() cache;
  final Future<String?> Function() temporary;

  @override
  Future<String?> getApplicationSupportPath() => support();

  @override
  Future<String?> getApplicationCachePath() => cache();

  @override
  Future<String?> getTemporaryPath() => temporary();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('uses the writable cache path when roaming support is denied', () async {
    final root = await Directory.systemTemp.createTemp('mjtv-path-test-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    final blockedFile = File('${root.path}${Platform.pathSeparator}blocked');
    await blockedFile.writeAsString('not a directory');
    final cache = Directory('${root.path}${Platform.pathSeparator}local-cache');
    final provider = WritableWindowsPathProvider(
      _FakePathProvider(
        support: () async => blockedFile.path,
        cache: () async => cache.path,
        temporary: () async => root.path,
      ),
    );

    expect(await provider.getApplicationSupportPath(), cache.path);
    expect(await cache.exists(), isTrue);
    expect(
      await cache
          .list()
          .where((entry) => entry.path.contains('.mjtv-support-probe-'))
          .isEmpty,
      isTrue,
    );
  });

  test('falls back to an app-specific temp directory when needed', () async {
    final root = await Directory.systemTemp.createTemp('mjtv-path-test-');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    final provider = WritableWindowsPathProvider(
      _FakePathProvider(
        support: () async => throw const FileSystemException('access denied'),
        cache: () async => throw const FileSystemException('access denied'),
        temporary: () async => root.path,
      ),
    );

    final supportPath = await provider.getApplicationSupportPath();
    expect(supportPath, '${root.path}${Platform.pathSeparator}MJ TV');
    expect(await Directory(supportPath!).exists(), isTrue);
  });
}
