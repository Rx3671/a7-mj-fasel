import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:fasel_plus/services/resilient_cookie_jar.dart';
import 'package:flutter_test/flutter_test.dart';

class _FailingCookieJar implements CookieJar {
  @override
  bool get ignoreExpires => true;

  @override
  Future<void> saveFromResponse(Uri uri, List<Cookie> cookies) async {
    throw const FileSystemException('storage access denied');
  }

  @override
  Future<List<Cookie>> loadForRequest(Uri uri) async {
    throw const FileSystemException('storage access denied');
  }

  @override
  Future<void> deleteAll() async {
    throw const FileSystemException('storage access denied');
  }

  @override
  Future<void> delete(Uri uri, [bool withDomainSharedCookie = false]) async {
    throw const FileSystemException('storage access denied');
  }
}

void main() {
  test(
    'filesystem failure falls back to memory without failing the request',
    () async {
      final jar = ResilientCookieJar(_FailingCookieJar());
      final uri = Uri.parse('https://example.test/profiles');
      final cookie = Cookie('session', 'test-value')..path = '/';

      await expectLater(jar.saveFromResponse(uri, [cookie]), completes);
      final loaded = await jar.loadForRequest(uri);
      expect(loaded, hasLength(1));
      expect(loaded.single.name, 'session');

      await expectLater(jar.delete(uri), completes);
      expect(await jar.loadForRequest(uri), isEmpty);
      await expectLater(jar.deleteAll(), completes);
    },
  );
}
