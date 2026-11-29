import 'dart:convert';
import 'dart:io';

import 'package:fasel_plus/core/utils/app_logger.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// `SharedPreferences` store that survives a non-writable app-data folder.
///
/// The stock Windows implementation writes to `%APPDATA%\<bundle id>\`, which a
/// sandboxed process token (or a locked profile folder) can read but not write.
/// That produced a stream of `Error saving preferences to disk:
/// PathAccessException …` lines while silently dropping every setting.
///
/// This store keeps the same JSON format and `flutter.` key prefix, then:
///  * uses the app support directory when it is writable (normal installs),
///  * otherwise moves to the temp directory and migrates the readable file, and
///  * falls back to an in-memory map when nothing is writable, so the session
///    keeps working and the console stays quiet.
class WritablePreferencesStore extends SharedPreferencesStorePlatform {
  WritablePreferencesStore._();

  static final WritablePreferencesStore instance =
      WritablePreferencesStore._();

  /// Routes `SharedPreferences` through this store. Call once, before the first
  /// `SharedPreferences.getInstance()`.
  static void install() {
    SharedPreferencesStorePlatform.instance = instance;
  }

  static const String _defaultPrefix = 'flutter.';
  static const String _fileName = 'shared_preferences.json';

  Map<String, Object> _cache = <String, Object>{};
  bool _loaded = false;
  Future<File?>? _fileFuture;

  Future<File?> _file() => _fileFuture ??= _resolveFile();

  /// Picks the first writable location: app support → temp → memory only.
  Future<File?> _resolveFile() async {
    final candidates = <String>[];

    try {
      final support = await getApplicationSupportDirectory();
      candidates.add('${support.path}${Platform.pathSeparator}$_fileName');
    } catch (_) {}

    try {
      final temp = await getTemporaryDirectory();
      candidates.add(
        '${temp.path}${Platform.pathSeparator}'
        'fasel_prefs${Platform.pathSeparator}$_fileName',
      );
    } catch (_) {}

    for (var i = 0; i < candidates.length; i++) {
      final path = candidates[i];
      final file = File(path);
      try {
        await file.parent.create(recursive: true);
        final probe = File(
          '${file.parent.path}${Platform.pathSeparator}.prefs_probe',
        );
        await probe.writeAsString('1', flush: true);
        await probe.delete();

        // First time on a fallback: carry over what the primary file still
        // contains (it is readable even when it is not writable).
        if (i > 0 && !await file.exists()) {
          final source = File(candidates.first);
          if (await source.exists()) {
            try {
              await file.writeAsString(await source.readAsString(), flush: true);
            } catch (_) {}
          }
        }
        return file;
      } catch (_) {
        continue;
      }
    }

    AppLogger.warning(
      'Preferences',
      'No writable preferences location, keeping settings in memory only',
    );
    return null;
  }

  Future<Map<String, Object>> _read() async {
    if (_loaded) return _cache;
    _loaded = true;

    final file = await _file();
    if (file == null) return _cache;
    try {
      if (await file.exists()) {
        final raw = await file.readAsString();
        if (raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            _cache = Map<String, Object>.from(decoded);
          }
        }
      }
    } catch (error) {
      AppLogger.warning('Preferences', 'Could not read preferences: $error');
    }
    return _cache;
  }

  Future<bool> _write() async {
    final file = await _file();
    if (file == null) return true; // memory-only mode still "succeeds"
    try {
      await file.writeAsString(jsonEncode(_cache), flush: true);
      return true;
    } catch (error) {
      AppLogger.warning('Preferences', 'Could not persist preferences: $error');
      return true; // memory copy is authoritative for this session
    }
  }

  @override
  Future<bool> clear() => clearWithParameters(
    ClearParameters(filter: PreferencesFilter(prefix: _defaultPrefix)),
  );

  @override
  Future<bool> clearWithPrefix(String prefix) => clearWithParameters(
    ClearParameters(filter: PreferencesFilter(prefix: prefix)),
  );

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) async {
    await _read();
    final filter = parameters.filter;
    _cache.removeWhere(
      (key, _) =>
          key.startsWith(filter.prefix) &&
          (filter.allowList?.contains(key) ?? true),
    );
    return _write();
  }

  @override
  Future<Map<String, Object>> getAll() => getAllWithParameters(
    GetAllParameters(filter: PreferencesFilter(prefix: _defaultPrefix)),
  );

  @override
  Future<Map<String, Object>> getAllWithPrefix(String prefix) =>
      getAllWithParameters(
        GetAllParameters(filter: PreferencesFilter(prefix: prefix)),
      );

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) async {
    await _read();
    final filter = parameters.filter;
    final result = <String, Object>{};
    for (final entry in _cache.entries) {
      if (entry.key.startsWith(filter.prefix) &&
          (filter.allowList?.contains(entry.key) ?? true)) {
        result[entry.key] = entry.value;
      }
    }
    return result;
  }

  @override
  Future<bool> remove(String key) async {
    await _read();
    _cache.remove(key);
    return _write();
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    await _read();
    _cache[key] = value;
    return _write();
  }
}
