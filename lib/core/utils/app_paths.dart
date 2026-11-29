import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

/// Filesystem locations the app can actually write to.
///
/// Every path provider call can fail on Windows: `getApplicationDocumentsDirectory`
/// resolves to `%USERPROFILE%\Documents`, which is often ACL-protected, and
/// `getApplicationSupportDirectory` fails when the executable sits in a
/// protected location (running the built exe from the Desktop is the usual
/// case). Both produced `PathAccessException … errno 5` here, and the cookie
/// store took the whole network layer down with it.
///
/// Every helper therefore walks a chain and ends at the system temp folder,
/// which is writable for any user — except [documentsForUser], where handing the
/// user a temp path would silently lose their file.
class AppPaths {
  AppPaths._();

  /// Per-user writable folder for caches and small state (cookie jar).
  static Future<Directory> writableBase() async {
    for (final candidate in <Future<Directory> Function()>[
      getApplicationSupportDirectory,
      getApplicationCacheDirectory,
    ]) {
      try {
        return await candidate();
      } catch (e) {
        debugPrint('[AppPaths] directory unavailable: $e');
      }
    }
    debugPrint('[AppPaths] falling back to the temp folder');
    return Directory.systemTemp;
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
        await dir.create(recursive: true);
        return dir;
      } catch (e) {
        debugPrint('[AppPaths] downloads directory unavailable: $e');
      }
    }
    return null;
  }
}
