import 'dart:io';

import 'package:fasel_plus/core/utils/api_cache.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

/// Downloads posters once and keeps them on disk.
///
/// The source URL is still the content host; only the file is local. Callers
/// get a path and hand it to the image widget, which then never re-requests
/// that poster. The file name is derived from the URL, so the same poster
/// always maps to the same file and is not fetched twice.
class PosterCache {
  const PosterCache._();

  static Directory? _dir;

  static Future<Directory> _cacheDir() async {
    final cached = _dir;
    if (cached != null) return cached;
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}posters');
    if (!dir.existsSync()) await dir.create(recursive: true);
    _dir = dir;
    return dir;
  }

  /// Deterministic, filesystem-safe name for a poster URL.
  static String _fileName(String url) {
    final hash = url.hashCode.toUnsigned(32).toRadixString(16);
    final tail = url
        .split('?')
        .first
        .split('/')
        .last
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final ext = tail.contains('.') ? tail.substring(tail.lastIndexOf('.')) : '.jpg';
    final stem = tail.length > 60 ? tail.substring(0, 60) : tail;
    return '${hash}_$stem$ext';
  }

  /// Returns the local path of [url], downloading it when missing.
  ///
  /// Returns null on failure; callers keep the remote URL then.
  static Future<String?> localPathFor(String url) async {
    if (url.isEmpty || !ApiCache.isCatalogueUrl(url)) return null;
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return File(url).existsSync() ? url : null;
    }

    try {
      final dir = await _cacheDir();
      final file = File('${dir.path}${Platform.pathSeparator}${_fileName(url)}');
      if (file.existsSync() && file.lengthSync() > 0) return file.path;

      final response = await Dio().get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: true,
          receiveTimeout: const Duration(seconds: 20),
        ),
      );
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty) return null;

      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (e) {
      debugPrint('[Poster] $e');
      return null;
    }
  }

  /// Cached path when present, without any network call.
  static Future<String?> cachedPathFor(String url) async {
    if (url.isEmpty || !ApiCache.isCatalogueUrl(url)) return null;
    if (!url.startsWith('http')) return File(url).existsSync() ? url : null;
    try {
      final dir = await _cacheDir();
      final file = File('${dir.path}${Platform.pathSeparator}${_fileName(url)}');
      return file.existsSync() ? file.path : null;
    } catch (_) {
      return null;
    }
  }

  /// Total bytes held by cached posters.
  static Future<int> size() async {
    try {
      final dir = await _cacheDir();
      var total = 0;
      for (final f in dir.listSync()) {
        if (f is File) total += f.lengthSync();
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> clear() async {
    try {
      final dir = await _cacheDir();
      if (dir.existsSync()) await dir.delete(recursive: true);
      _dir = null;
    } catch (_) {}
  }
}
