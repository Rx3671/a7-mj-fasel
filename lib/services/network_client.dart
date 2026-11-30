import 'dart:io';
import 'dart:convert';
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
  }) async {
    return _request('GET', path, headers: headers, referer: referer, cookieJar: cookieJar, isFullUrl: isFullUrl);
  }

  /// Low-level POST request with performance tracking
  Future<FastResponse> post(
    String path, {
    dynamic data,
    Map<String, String>? headers,
    String? referer,
    CookieJar? cookieJar,
    bool isFullUrl = false,
  }) async {
    return _request('POST', path, data: data, headers: headers, referer: referer, cookieJar: cookieJar, isFullUrl: isFullUrl);
  }

  Future<FastResponse> _request(
    String method,
    String path, {
    dynamic data,
    Map<String, String>? headers,
    String? referer,
    CookieJar? cookieJar,
    bool isFullUrl = false,
  }) async {
    final sw = Stopwatch()..start();
    String currentUrl = isFullUrl ? path : '${BaseService.baseUrl}${path.startsWith('/') ? '' : '/'}$path';
    int redirectCount = 0;
    const int maxRedirects = 5;

    try {
      while (redirectCount <= maxRedirects) {
        final uri = Uri.parse(currentUrl);
        final request = await _client.openUrl(method, uri);
        
        // Ensure redirects are handled manually to capture cookies
        request.followRedirects = false;
        
        // Default Headers
        request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
        request.headers.set(HttpHeaders.acceptHeader, 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8');
        request.headers.set(HttpHeaders.acceptLanguageHeader, 'ar,en-US;q=0.9,en;q=0.8');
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
            final cookies = await cookieJar.loadForRequest(uri);
            request.cookies.addAll(cookies);
          } catch (e) {
            debugPrint('Cookie load skipped for $uri: $e');
          }
        }

        // Body (only for the first request in the chain)
        if (data != null && redirectCount == 0) {
          String body;
          if (data is Map) {
            body = data.entries.map((e) => '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value.toString())}').join('&');
            request.headers.set(HttpHeaders.contentTypeHeader, 'application/x-www-form-urlencoded');
          } else {
            body = data.toString();
          }
          request.write(body);
        }

        final response = await request.close();
        
        // Save Response Cookies to CookieJar
        if (cookieJar != null) {
          final cookies = response.cookies.map((c) => Cookie(c.name, c.value)
            ..domain = c.domain ?? uri.host
            ..path = c.path ?? '/'
            ..httpOnly = c.httpOnly
            ..secure = c.secure
            ..expires = c.expires
            ..maxAge = c.maxAge
          ).toList();
          await cookieJar.saveFromResponse(uri, cookies);
        }

        // Handle Redirect
        if (response.statusCode >= 300 && response.statusCode < 400) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location != null) {
            final target = uri.resolve(location);
            if (!const {'http', 'https'}.contains(target.scheme)) {
              await response.drain<void>();
              throw const FormatException('Unsupported redirect scheme');
            }
            if (target.origin != uri.origin && headers != null) {
              headers = Map<String, String>.of(headers)
                ..removeWhere((name, _) => const {'cookie', 'authorization', 'proxy-authorization'}
                    .contains(name.toLowerCase()));
            }
            await response.drain<void>();
            currentUrl = target.toString();
            redirectCount++;
            // Subsequent requests in redirect chain are GET
            method = 'GET';
            data = null; 
            continue;
          }
        }

        final body = await response.transform(utf8.decoder).join();
        sw.stop();

        final fastResponse = FastResponse(
          statusCode: response.statusCode,
          data: body,
          requestTimeMs: sw.elapsedMilliseconds,
          url: currentUrl,
        );

        if (sw.elapsedMilliseconds > 800) {
          AppLogger.warning('NetworkClient', 'Slow response: $method ${uri.path} took ${sw.elapsedMilliseconds}ms');
        }

        return fastResponse;
      }

      throw Exception('Too many redirects');
    } catch (e, stack) {
      sw.stop();
      AppLogger.error('NetworkClient', 'Failed to execute $method $currentUrl', e, stack);
      return FastResponse(statusCode: 500, data: '', requestTimeMs: sw.elapsedMilliseconds, url: currentUrl, error: e.toString());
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
