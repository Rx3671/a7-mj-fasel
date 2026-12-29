import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

/// Filesystem locations the app can actually write to.
///
/// Path-provider calls can return directories which exist but are not writable
/// under the current Windows account. Each candidate is verified with a real
/// create/write/delete probe before the app uses it; the system temp folder is
/// only a final candidate because it can also be denied by policy.
typedef DirectoryProvider = Future<Directory> Function();

class AppPaths {
  AppPaths._();

  static int _probeSequence = 0;

  /// Per-user writable folder for caches and small state (cookie jar).
  static Future<Directory> writableBase({
    List<DirectoryProvider>? candidates,
  }) async {
    final providers =
        candidates ??
        <DirectoryProvider>[
          getApplicationSupportDirectory,
          getApplicationCacheDirectory,
          () async {
            final downloads = await getDownloadsDirectory();
            if (downloads == null) {
              throw const FileSystemException('Downloads folder unavailable');
            }
            return Directory('${downloads.path}${Platform.pathSeparator}MJ TV');
          },
          () async => Directory(
            '${Directory.current.path}${Platform.pathSeparator}.mjtv-runtime',
          ),
          () async => Directory.systemTemp,
        ];

    for (final candidate in providers) {
      try {
        final directory = await candidate();
        await ensureWritableDirectory(directory);
        return directory;
      } catch (error) {
        debugPrint(
          '[AppPaths] candidate unavailable (${error.runtimeType}); trying next location.',
        );
      }
    }
    throw const FileSystemException(
      'No writable application data directory is available',
    );
  }

  /// Creates [directory] and verifies that files can be written and removed.
  static Future<void> ensureWritableDirectory(Directory directory) async {
    await directory.create(recursive: true);
    final probe = File(
      '${directory.path}${Platform.pathSeparator}.mjtv-write-probe-'
      '${DateTime.now().microsecondsSinceEpoch}-${_probeSequence++}',
    );
    try {
      await probe.writeAsBytes(const <int>[0x4d, 0x4a], flush: true);
    } finally {
      if (await probe.exists()) {
        await probe.delete();
      }
    }
  }

  /// Folder for user-visible downloads.
  ///
  /// Uses the platform's Downloads folder when it exists and is writable, then
  /// the per-user Documents folder. Unlike [writableBase] there is no temp
  /// fallback: a download the user cannot find is worse than a failed one.
  static Future<Directory?> downloads() async {
    for (final candidate in <Future<Directory?> Function()>[
      getDownloadsDirectory,
      getApplicationDocumentsDirectory,
    ]) {
      try {
        final dir = await candidate();
        if (dir == null) continue;
        await ensureWritableDirectory(dir);
        return dir;
      } catch (e) {
        debugPrint('[AppPaths] downloads directory unavailable: $e');
      }
    }
    return null;
  }
}
