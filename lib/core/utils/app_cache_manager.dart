import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:fasel_plus/core/utils/app_logger.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';

/// Image cache manager that cannot take the app down when the app-data folder
/// is not writable.
///
/// `DefaultCacheManager` keeps its index in `JsonCacheInfoRepository`, which
/// writes `libCachedImageData.json` into
/// `%APPDATA%\<bundle id>\` on Windows. In restricted environments (sandboxed
/// process tokens, locked profile folders) that write fails with
/// `PathAccessException` and — because it happens inside the package's async
/// file saver — surfaces as an unhandled exception.
///
/// This manager:
///  * probes the cache folder before use and keeps the index in the temp
///    directory (the same place the cached image files already go), and
///  * isolates every index operation, disabling persistence instead of
///    crashing. Images keep loading/downloading; only the cross-session disk
///    index is lost.
class AppCacheManager extends CacheManager with ImageCacheManager {
  static const String cacheKey = 'fasel_image_cache';

  static final AppCacheManager instance = AppCacheManager._();

  AppCacheManager._()
    : super(
        Config(
          cacheKey,
          stalePeriod: const Duration(days: 14),
          maxNrOfCacheObjects: 250,
          repo: SafeCacheInfoRepository(),
        ),
      );

  /// Routes every `CachedNetworkImage` / `CachedNetworkImageProvider` that
  /// does not name its own manager through this resilient one.
  static void install() {
    CachedNetworkImageProvider.defaultCacheManager = instance;
  }
}

/// Wraps [JsonCacheInfoRepository] so a non-writable cache folder degrades to
/// an ephemeral (in-memory) index instead of throwing.
class SafeCacheInfoRepository implements CacheInfoRepository {
  SafeCacheInfoRepository({
    this.indexFileName = 'fasel_image_cache_index.json',
  });

  final String indexFileName;

  JsonCacheInfoRepository? _delegate;
  bool _initialized = false;
  bool _disabled = false;

  bool get isPersistent => !_disabled && _delegate != null;

  Future<JsonCacheInfoRepository?> _repo() async {
    if (_disabled) return null;
    final existing = _delegate;
    if (existing != null) return existing;
    if (_initialized) return null;
    _initialized = true;

    try {
      final directory = await getTemporaryDirectory();

      // Probe: some environments can read app data but not write it.
      final probe = File(
        '${directory.path}${Platform.pathSeparator}.fasel_cache_probe',
      );
      await probe.writeAsString('1', flush: true);
      await probe.delete();

      final delegate = JsonCacheInfoRepository.withFile(
        File(
          '${directory.path}${Platform.pathSeparator}$indexFileName',
        ),
      );
      await delegate.open();
      _delegate = delegate;
      return delegate;
    } catch (error) {
      _disable(error);
      return null;
    }
  }

  void _disable(Object error) {
    if (_disabled) return;
    _disabled = true;
    _delegate = null;
    AppLogger.warning(
      'Cache',
      'Image cache index not writable, continuing without it: $error',
    );
  }

  Future<T> _guard<T>(
    Future<T> Function(JsonCacheInfoRepository repo) action,
    T fallback,
  ) async {
    final repo = await _repo();
    if (repo == null) return fallback;
    try {
      return await action(repo);
    } catch (error) {
      _disable(error);
      return fallback;
    }
  }

  @override
  Future<bool> exists() => _guard((repo) => repo.exists(), false);

  @override
  Future<bool> open() => _guard((repo) => repo.open(), true);

  @override
  Future<dynamic> updateOrInsert(CacheObject cacheObject) =>
      _guard((repo) => repo.updateOrInsert(cacheObject), null);

  @override
  Future<CacheObject> insert(
    CacheObject cacheObject, {
    bool setTouchedToNow = true,
  }) => _guard(
    (repo) => repo.insert(cacheObject, setTouchedToNow: setTouchedToNow),
    cacheObject,
  );

  @override
  Future<CacheObject?> get(String key) => _guard((repo) => repo.get(key), null);

  @override
  Future<int> delete(int id) => _guard((repo) => repo.delete(id), 1);

  @override
  Future<int> deleteAll(Iterable<int> ids) =>
      _guard((repo) => repo.deleteAll(ids), ids.length);

  @override
  Future<int> update(CacheObject cacheObject, {bool setTouchedToNow = true}) =>
      _guard(
        (repo) => repo.update(cacheObject, setTouchedToNow: setTouchedToNow),
        1,
      );

  @override
  Future<List<CacheObject>> getAllObjects() =>
      _guard((repo) => repo.getAllObjects(), const []);

  @override
  Future<List<CacheObject>> getObjectsOverCapacity(int capacity) =>
      _guard((repo) => repo.getObjectsOverCapacity(capacity), const []);

  @override
  Future<List<CacheObject>> getOldObjects(Duration maxAge) =>
      _guard((repo) => repo.getOldObjects(maxAge), const []);

  @override
  Future<bool> close() => _guard((repo) => repo.close(), true);

  @override
  Future<void> deleteDataFile() => _guard((repo) => repo.deleteDataFile(), null);
}
