import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/foundation.dart' show debugPrint;

/// Keeps HTTP requests working if the platform's cookie file becomes
/// inaccessible after startup. Cookies are held in memory first; persistence is
/// best-effort and is disabled after its first filesystem error.
class ResilientCookieJar implements CookieJar {
  ResilientCookieJar(CookieJar persistent) : _persistent = persistent;

  @override
  bool get ignoreExpires => true;

  final CookieJar _memory = CookieJar(ignoreExpires: true);
  CookieJar? _persistent;

  @override
  Future<void> saveFromResponse(Uri uri, List<Cookie> cookies) async {
    await _memory.saveFromResponse(uri, cookies);
    final persistent = _persistent;
    if (persistent == null) return;
    try {
      await persistent.saveFromResponse(uri, cookies);
    } catch (error) {
      _disablePersistence(error);
    }
  }

  @override
  Future<List<Cookie>> loadForRequest(Uri uri) async {
    final persistent = _persistent;
    if (persistent != null) {
      try {
        final cookies = await persistent.loadForRequest(uri);
        await _memory.saveFromResponse(uri, cookies);
        return cookies;
      } catch (error) {
        _disablePersistence(error);
      }
    }
    return _memory.loadForRequest(uri);
  }

  @override
  Future<void> deleteAll() async {
    await _memory.deleteAll();
    await _withPersistence((jar) => jar.deleteAll());
  }

  @override
  Future<void> delete(Uri uri, [bool withDomainSharedCookie = false]) async {
    await _memory.delete(uri, withDomainSharedCookie);
    await _withPersistence((jar) => jar.delete(uri, withDomainSharedCookie));
  }

  Future<void> _withPersistence(
    Future<void> Function(CookieJar) operation,
  ) async {
    final persistent = _persistent;
    if (persistent == null) return;
    try {
      await operation(persistent);
    } catch (error) {
      _disablePersistence(error);
    }
  }

  void _disablePersistence(Object error) {
    if (_persistent == null) return;
    _persistent = null;
    debugPrint(
      '[CookieJar] persistence disabled after storage failure '
      '(${error.runtimeType}); continuing in memory.',
    );
  }
}
