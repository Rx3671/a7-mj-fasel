import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fasel_plus/services/network_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'deadline includes the complete response body, not just headers',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final headersSent = Completer<void>();
      server.listen((request) async {
        request.response.write('first chunk');
        await request.response.flush();
        headersSent.complete();
        await Future<void>.delayed(const Duration(milliseconds: 750));
        try {
          await request.response.close();
        } catch (_) {
          // The client intentionally abandoned the slow body.
        }
      });
      try {
        final pending = NetworkClient().get(
          'http://127.0.0.1:${server.port}/slow',
          isFullUrl: true,
          timeout: const Duration(milliseconds: 300),
        );
        await headersSent.future.timeout(const Duration(seconds: 2));
        final result = await pending;
        expect(result.isSuccess, isFalse);
        expect(result.error, contains('TimeoutException'));
        expect(result.requestTimeMs, lessThan(700));
      } finally {
        await server.close(force: true);
      }
    },
  );

  for (final status in [
    HttpStatus.temporaryRedirect,
    HttpStatus.permanentRedirect,
  ]) {
    test('$status preserves POST method and body across redirect', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        if (request.uri.path == '/start') {
          request.response.statusCode = status;
          request.response.headers.set(HttpHeaders.locationHeader, '/target');
          await request.response.close();
        } else {
          final body = await request
              .cast<List<int>>()
              .transform(utf8.decoder)
              .join();
          request.response.write('${request.method}:$body');
          await request.response.close();
        }
      });
      try {
        final result = await NetworkClient().post(
          'http://127.0.0.1:${server.port}/start',
          data: 'payload',
          isFullUrl: true,
          timeout: const Duration(seconds: 2),
        );
        expect(result.statusCode, HttpStatus.ok);
        expect(result.data, 'POST:payload');
      } finally {
        await server.close(force: true);
      }
    });
  }

  test(
    'cross-origin 307 does not forward Referer, credentials or POST body',
    () async {
      final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      target.listen((request) async {
        final body = await request
            .cast<List<int>>()
            .transform(utf8.decoder)
            .join();
        request.response.write(
          [
            request.method,
            request.headers.value(HttpHeaders.refererHeader) ?? '',
            request.headers.value(HttpHeaders.authorizationHeader) ?? '',
            request.headers.value(HttpHeaders.cookieHeader) ?? '',
            body,
          ].join('|'),
        );
        await request.response.close();
      });
      final source = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      source.listen((request) async {
        request.response.statusCode = HttpStatus.temporaryRedirect;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${target.port}/target',
        );
        await request.response.close();
      });
      try {
        final response = await NetworkClient().post(
          'http://127.0.0.1:${source.port}/start',
          isFullUrl: true,
          data: 'sensitive=form',
          referer: 'http://127.0.0.1:${source.port}/private?token=secret',
          headers: {
            'Authorization': 'Bearer secret',
            'Cookie': 'session=secret',
            'Referer': 'http://127.0.0.1:${source.port}/override?token=secret',
          },
          timeout: const Duration(seconds: 2),
        );
        expect(response.statusCode, HttpStatus.ok);
        expect(
          response.data,
          startsWith('GET|http://127.0.0.1:${target.port}/target|||'),
        );
        expect(response.data, isNot(contains('secret')));
        expect(response.data, isNot(contains('sensitive')));
      } finally {
        await source.close(force: true);
        await target.close(force: true);
      }
    },
  );
}
