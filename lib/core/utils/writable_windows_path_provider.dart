import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// Routes Windows application-support files away from a locked Roaming profile.
///
/// `flutter_secure_storage` stores its encrypted DPAPI file under the support
/// directory. On managed or damaged Windows profiles, path_provider can throw
/// while creating `%APPDATA%\\MJ TV`; an exception from that plugin can escape
/// startup or account operations. Keep the normal path when it is writable,
/// then try LocalAppData and finally an app-specific directory under TEMP.
class WritableWindowsPathProvider extends PathProviderPlatform {
  WritableWindowsPathProvider(this._delegate);

  final PathProviderPlatform _delegate;
  Future<String?>? _supportPath;
  static int _probeSequence = 0;

  /// Installs a delegating provider before any secure-storage access.
  static void install() {
    if (!Platform.isWindows) return;
    final current = PathProviderPlatform.instance;
    if (current is WritableWindowsPathProvider) return;
    PathProviderPlatform.instance = WritableWindowsPathProvider(current);
  }

  @override
  Future<String?> getApplicationSupportPath() =>
      _supportPath ??= _resolveWritableSupportPath();

  Future<String?> _resolveWritableSupportPath() async {
    final candidates = <Future<String?> Function()>[
      _delegate.getApplicationSupportPath,
      _delegate.getApplicationCachePath,
      () async {
        final temporary = await _delegate.getTemporaryPath();
        if (temporary == null || temporary.isEmpty) return null;
        return '$temporary${Platform.pathSeparator}MJ TV';
      },
      () async => '${Directory.systemTemp.path}${Platform.pathSeparator}MJ TV',
    ];

    for (final resolve in candidates) {
      try {
        final path = await resolve();
        if (path == null || path.isEmpty || !await _canWrite(path)) continue;
        return path;
      } catch (error) {
        debugPrint(
          '[AppPaths] Windows support location unavailable; trying fallback: $error',
        );
      }
    }

    throw const FileSystemException(
      'No writable Windows application-support directory is available',
    );
  }

  Future<bool> _canWrite(String path) async {
    final directory = Directory(path);
    File? probe;
    try {
      await directory.create(recursive: true);
      probe = File(
        '${directory.path}${Platform.pathSeparator}'
        '.mjtv-support-probe-'
        '${DateTime.now().microsecondsSinceEpoch}-${_probeSequence++}',
      );
      await probe.writeAsBytes(const <int>[0x4d, 0x4a], flush: true);
      return true;
    } catch (_) {
      return false;
    } finally {
      try {
        if (probe != null && await probe.exists()) await probe.delete();
      } catch (_) {
        // Probe cleanup must not prevent trying the next directory.
      }
    }
  }

  @override
  Future<String?> getTemporaryPath() => _delegate.getTemporaryPath();

  @override
  Future<String?> getLibraryPath() => _delegate.getLibraryPath();

  @override
  Future<String?> getApplicationDocumentsPath() =>
      _delegate.getApplicationDocumentsPath();

  @override
  Future<String?> getApplicationCachePath() =>
      _delegate.getApplicationCachePath();

  @override
  Future<String?> getExternalStoragePath() =>
      _delegate.getExternalStoragePath();

  @override
  Future<List<String>?> getExternalCachePaths() =>
      _delegate.getExternalCachePaths();

  @override
  Future<List<String>?> getExternalStoragePaths({StorageDirectory? type}) =>
      _delegate.getExternalStoragePaths(type: type);

  @override
  Future<String?> getDownloadsPath() => _delegate.getDownloadsPath();
}
