import 'dart:io';
import 'dart:convert';
import 'dart:async';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/core/utils/app_logger.dart';
import 'package:flutter/foundation.dart' show debugPrint;

/// Unified High-Performance Networking System for the entire project.
///
/// Key Pillars:
/// 1. Performance-First: direct dart:io HttpClient (No overhead).
/// 2. Resource Optimization: Singleton with TCP Connection Pooling (Keep-Alive).
/// 3. Speed: Minimal abstractions, direct stream processing.
/// 4. Metrics: Integrated Request & Parse timing.
class NetworkClient {
  static final NetworkClient _instance = NetworkClient._internal();
  factory NetworkClient() => _instance;

  late final HttpClient _client;

  // Standard Browser User-Agent (aligned with BaseService)
  final String _userAgent = BaseService.userAgent;

  NetworkClient._internal() {
    _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 20)
      ..maxConnectionsPerHost = 30;
  }

  /// Low-level GET request with performance tracking
  Future<FastResponse> get(
    String path, {
    Map<String, String>? headers,
    String? referer,
    CookieJar? cookieJar,
    bool isFullUrl = false,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    return _request(
      'GET',
      path,
      headers: headers,
      referer: referer,
      cookieJar: cookieJar,
      isFullUrl: isFullUrl,
      timeout: timeout,
    );
  }

  /// Low-level POST request with performance tracking
  Future<FastResponse> post(
    String path, {
    dynamic data,
    Map<String, String>? headers,
    String? referer,
    CookieJar? cookieJar,
    bool isFullUrl = false,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    return _request(
      'POST',
      path,
      data: data,
      headers: headers,
      referer: referer,
      cookieJar: cookieJar,
      isFullUrl: isFullUrl,
      timeout: timeout,
    );
  }

  Future<FastResponse> _request(
    String method,
    String path, {
    dynamic data,
    Map<String, String>? headers,
    String? referer,
    CookieJar? cookieJar,
    bool isFullUrl = false,
    required Duration timeout,
  }) async {
    final sw = Stopwatch()..start();
    HttpClientRequest? activeRequest;
    StreamSubscription<String>? bodySubscription;
    final expired = Completer<void>();
    // One deadline covers redirects, cookie I/O, response headers and the last
    // byte of the body (connectionTimeout alone only covers establishing TCP).
    final deadline = Timer(timeout, () {
      if (!expired.isCompleted) expired.complete();
      try {
        activeRequest?.abort(
          TimeoutException('HTTP deadline exceeded', timeout),
        );
      } catch (_) {
        // The request may already be closed while its response is streaming.
      }
      final subscription = bodySubscription;
      if (subscription != null) unawaited(subscription.cancel());
    });
    Future<T> bounded<T>(Future<T> operation) => Future.any([
      operation,
      expired.future.then<T>(
        (_) => throw TimeoutException('HTTP deadline exceeded', timeout),
      ),
    ]);
    String currentUrl = isFullUrl
        ? path
        : '${BaseService.baseUrl}${path.startsWith('/') ? '' : '/'}$path';
    int redirectCount = 0;
    const int maxRedirects = 5;

    try {
      while (redirectCount <= maxRedirects) {
        final uri = Uri.parse(currentUrl);
        final opening = _client.openUrl(method, uri);
        // If opening completes only after the deadline, do not leave its socket
        // idle just because the caller already received the timeout response.
        unawaited(
          opening.then((request) {
            if (expired.isCompleted) {
              try {
                request.abort();
              } catch (_) {
                // A failed late open has no socket left to release.
              }
            }
          }, onError: (Object error, StackTrace stack) {}),
        );
        final request = await bounded(opening);
        activeRequest = request;

        // Ensure redirects are handled manually to capture cookies
        request.followRedirects = false;

        // Default Headers
        request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
        request.headers.set(
          HttpHeaders.acceptHeader,
          'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8',
        );
        request.headers.set(
          HttpHeaders.acceptLanguageHeader,
          'ar,en-US;q=0.9,en;q=0.8',
        );
        request.headers.set(HttpHeaders.refererHeader, referer ?? currentUrl);
        request.headers.set(HttpHeaders.connectionHeader, 'keep-alive');

        // Browser-like Sec headers
        request.headers.set('Sec-Fetch-Dest', 'document');
        request.headers.set('Sec-Fetch-Mode', 'navigate');
        request.headers.set('Sec-Fetch-Site', 'same-origin');
        request.headers.set('Sec-Fetch-User', '?1');
        request.headers.set('Upgrade-Insecure-Requests', '1');

        // Custom Headers
        headers?.forEach((key, value) => request.headers.set(key, value));

        // Cookies.
        //
        // A failing cookie store must never fail the request: the jar lives on
        // disk, and an unwritable folder used to abort every GET with
        // `PathAccessException … /Documents/.cookies`. Losing the session
        // cookies costs a re-login; losing the request costs the whole screen.
        if (cookieJar != null) {
          try {
            final cookies = await bounded(cookieJar.loadForRequest(uri));
            request.cookies.addAll(cookies);
          } catch (e) {
            debugPrint('Cookie load skipped for $uri: $e');
          }
        }

        // Body (only for the first request in the chain)
        if (data != null) {
          String body;
          if (data is Map) {
            body = data.entries
                .map(
                  (e) =>
                      '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value.toString())}',
                )
                .join('&');
            request.headers.set(
              HttpHeaders.contentTypeHeader,
              'application/x-www-form-urlencoded',
            );
          } else {
            body = data.toString();
          }
          request.write(body);
        }

        final response = await bounded(request.close());

        // Save Response Cookies to CookieJar
        if (cookieJar != null) {
          final cookies = response.cookies
              .map(
                (c) => Cookie(c.name, c.value)
                  ..domain = c.domain ?? uri.host
                  ..path = c.path ?? '/'
                  ..httpOnly = c.httpOnly
                  ..secure = c.secure
                  ..expires = c.expires
                  ..maxAge = c.maxAge,
              )
              .toList();
          await bounded(cookieJar.saveFromResponse(uri, cookies));
        }

        // Handle Redirect
        if (response.statusCode >= 300 && response.statusCode < 400) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location != null) {
            final target = uri.resolve(location);
            if (!const {'http', 'https'}.contains(target.scheme)) {
              await bounded(response.drain<void>());
              throw const FormatException('Unsupported redirect scheme');
            }
            final crossOrigin = target.origin != uri.origin;
            if (crossOrigin) {
              // Do not carry the caller's Referer (which may include a signed
              // URL or query) to a different host. Explicit credentials are
              // stripped as before; cookie jars still use the target origin.
              referer = null;
              if (headers != null) {
                headers = Map<String, String>.of(headers)
                  ..removeWhere(
                    (name, _) => const {
                      'cookie',
                      'authorization',
                      'proxy-authorization',
                      'referer',
                    }.contains(name.toLowerCase()),
                  );
              }
            }
            await bounded(response.drain<void>());
            currentUrl = target.toString();
            redirectCount++;
            // Replay 307/308 bodies only within the original origin. A
            // cross-origin redirect must not forward login/form payloads.
            if (crossOrigin ||
                (response.statusCode != HttpStatus.temporaryRedirect &&
                    response.statusCode != HttpStatus.permanentRedirect)) {
              method = 'GET';
              data = null;
            }
            continue;
          }
        }

        final bodyBuffer = StringBuffer();
        final bodyDone = Completer<String>();
        bodySubscription = response
            .transform(utf8.decoder)
            .listen(
              bodyBuffer.write,
              onError: (Object error, StackTrace stack) {
                if (!bodyDone.isCompleted) bodyDone.completeError(error, stack);
              },
              onDone: () {
                if (!bodyDone.isCompleted) {
                  bodyDone.complete(bodyBuffer.toString());
                }
              },
              cancelOnError: true,
            );
        final body = await bounded(bodyDone.future);
        bodySubscription = null;
        sw.stop();

        final fastResponse = FastResponse(
          statusCode: response.statusCode,
          data: body,
          requestTimeMs: sw.elapsedMilliseconds,
          url: currentUrl,
        );

        if (sw.elapsedMilliseconds > 800) {
          AppLogger.warning(
            'NetworkClient',
            'Slow response: $method ${uri.path} took ${sw.elapsedMilliseconds}ms',
          );
        }

        return fastResponse;
      }

      throw Exception('Too many redirects');
    } catch (e, stack) {
      sw.stop();
      AppLogger.error(
        'NetworkClient',
        'Failed to execute $method $currentUrl',
        e,
        stack,
      );
      return FastResponse(
        statusCode: 500,
        data: '',
        requestTimeMs: sw.elapsedMilliseconds,
        url: currentUrl,
        error: e.toString(),
      );
    } finally {
      deadline.cancel();
    }
  }
}

class FastResponse {
  final int statusCode;
  final String data;
  final int requestTimeMs;
  final String url;
  final String? error;

  FastResponse({
    required this.statusCode,
    required this.data,
    required this.requestTimeMs,
    required this.url,
    this.error,
  });

  bool get isSuccess => statusCode >= 200 && statusCode < 300;

  Map<String, dynamic> json() {
    try {
      return jsonDecode(data);
    } catch (_) {
      return {};
    }
  }
}
