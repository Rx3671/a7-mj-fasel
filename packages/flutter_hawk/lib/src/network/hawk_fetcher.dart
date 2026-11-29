/// HTTP client wrapper optimized for web scraping.
///
/// Wraps [Dio] with hawk-specific defaults: browser-like User-Agent,
/// cookie management, retry policy, content stripping, and request
/// profiling hooks.
library;

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:cookie_jar/cookie_jar.dart';

import '../core/hawk_config.dart';
import '../models/hawk_error.dart';
import 'request_config.dart';
import 'retry_policy.dart';

/// Fetch result containing the response body and timing information.
class FetchResult {
  final String body;
  final int statusCode;
  final Duration duration;
  final Map<String, List<String>> headers;

  const FetchResult({
    required this.body,
    required this.statusCode,
    required this.duration,
    this.headers = const {},
  });
}

class HawkFetcher {
  final HawkConfig config;
  late final Dio _dio;
  late final CookieJar _cookieJar;
  bool _initialized = false;

  HawkFetcher({required this.config});

  /// Initializes the Dio client and cookie jar.
  /// Must be called before making requests. Safe to call multiple times.
  Future<void> init() async {
    if (_initialized) return;

    _cookieJar = CookieJar();

    _dio = Dio(BaseOptions(
      baseUrl: config.baseUrl ?? '',
      connectTimeout: config.connectTimeout,
      receiveTimeout: config.requestTimeout,
      sendTimeout: config.connectTimeout,
      headers: {
        'User-Agent': config.userAgent ?? _defaultUserAgent,
        'Connection': 'keep-alive',
        ...config.defaultHeaders,
      },
      validateStatus: (status) => status != null && status < 500,
    ));

    // Connection pooling for IO clients
    try {
      // ignore: deprecated_member_use
      (_dio.httpClientAdapter as IOHttpClientAdapter).onHttpClientCreate =
          (client) {
        client.idleTimeout = const Duration(seconds: 15);
        client.connectionTimeout = config.connectTimeout;
        return client;
      };
    } catch (_) {
      // Web platform doesn't support IOHttpClientAdapter
    }

    if (config.enableCookies) {
      _dio.interceptors.add(CookieManager(_cookieJar));
    }

    // Retry interceptor
    _dio.interceptors.add(_RetryInterceptor(
      dio: _dio,
      policy: config.retryPolicy,
      enableLogs: config.enableDebugLogs,
    ));

    _initialized = true;
  }

  /// Fetches the given [url] and returns the response body as a string.
  ///
  /// Throws [NetworkError] or [TimeoutError] on failure.
  Future<FetchResult> fetch(String url, {RequestConfig? request}) async {
    await init();

    final stopwatch = Stopwatch()..start();
    final reqConfig = request ?? const RequestConfig();

    try {
      final response = await _dio.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          headers: {
            'Accept':
                'text/html,application/xhtml+xml;q=0.9,*/*;q=0.8',
            'Accept-Language': 'ar,en-US;q=0.9,en;q=0.8',
            if (reqConfig.referer != null) 'Referer': reqConfig.referer!,
            if (reqConfig.isHtmlPageFetch) ...{
              'Sec-Fetch-Dest': 'document',
              'Sec-Fetch-Mode': 'navigate',
              'Sec-Fetch-Site': 'same-origin',
              'Upgrade-Insecure-Requests': '1',
            },
            ...?reqConfig.headers,
          },
          receiveTimeout: reqConfig.timeout ?? config.requestTimeout,
          followRedirects: reqConfig.followRedirects,
          maxRedirects: reqConfig.maxRedirects,
          extra: {
            if (reqConfig.isHtmlPageFetch) '_htmlPage': true,
            ...?reqConfig.extra,
          },
        ),
      );

      stopwatch.stop();

      if (response.statusCode == null || response.statusCode! >= 400) {
        throw NetworkError(
          'HTTP ${response.statusCode} for $url',
          statusCode: response.statusCode,
          url: url,
        );
      }

      return FetchResult(
        body: response.data ?? '',
        statusCode: response.statusCode!,
        duration: stopwatch.elapsed,
        headers: response.headers.map,
      );
    } on DioException catch (e) {
      stopwatch.stop();

      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout) {
        throw TimeoutError(
          'Request timed out for $url',
          timeout: reqConfig.timeout ?? config.requestTimeout,
          url: url,
          cause: e,
        );
      }

      throw NetworkError(
        'Network error for $url: ${e.message}',
        statusCode: e.response?.statusCode,
        url: url,
        cause: e,
      );
    }
  }

  /// Performs a POST request (used for API fallback extraction).
  Future<FetchResult> post(
    String url, {
    Map<String, dynamic>? data,
    RequestConfig? request,
  }) async {
    await init();

    final stopwatch = Stopwatch()..start();
    final reqConfig = request ?? const RequestConfig();

    try {
      final response = await _dio.post<String>(
        url,
        data: data,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: {
            'X-Requested-With': 'XMLHttpRequest',
            'Accept': '*/*',
            if (reqConfig.referer != null) 'Referer': reqConfig.referer!,
            ...?reqConfig.headers,
          },
          receiveTimeout: reqConfig.timeout ?? config.requestTimeout,
        ),
      );

      stopwatch.stop();

      return FetchResult(
        body: response.data ?? '',
        statusCode: response.statusCode ?? 0,
        duration: stopwatch.elapsed,
        headers: response.headers.map,
      );
    } on DioException catch (e) {
      stopwatch.stop();
      throw NetworkError(
        'POST failed for $url: ${e.message}',
        statusCode: e.response?.statusCode,
        url: url,
        cause: e,
      );
    }
  }

  /// Provides direct access to the underlying Dio instance.
  /// Use sparingly — prefer [fetch] and [post].
  Dio get dio {
    if (!_initialized) {
      throw StateError('HawkFetcher not initialized. Call init() first.');
    }
    return _dio;
  }

  /// Access the cookie jar for session management.
  CookieJar get cookieJar => _cookieJar;

  /// Clears all cookies.
  Future<void> clearCookies() async {
    await _cookieJar.deleteAll();
  }

  void dispose() {
    _dio.close();
  }

  static const _defaultUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/120.0.0.0 Safari/537.36';
}

/// Internal retry interceptor using [RetryPolicy].
class _RetryInterceptor extends Interceptor {
  final Dio dio;
  final RetryPolicy policy;
  final bool enableLogs;

  _RetryInterceptor({
    required this.dio,
    required this.policy,
    this.enableLogs = false,
  });

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    // Strip X-Requested-With for full HTML page fetches
    if (options.extra['_htmlPage'] == true) {
      options.headers.remove('X-Requested-With');
      options.headers.remove('x-requested-with');
    }
    options.extra['_retryCount'] ??= 0;
    handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final retries = err.requestOptions.extra['_retryCount'] as int? ?? 0;

    final isTransient = err.type == DioExceptionType.connectionTimeout ||
        err.type == DioExceptionType.receiveTimeout ||
        err.type == DioExceptionType.sendTimeout ||
        err.type == DioExceptionType.connectionError ||
        policy.isRetryableStatus(err.response?.statusCode);

    if (isTransient && policy.shouldRetry(retries)) {
      final backoff = policy.backoffFor(retries);
      if (enableLogs) {
        print('[HawkFetcher] Retry ${retries + 1}/${policy.maxRetries} '
            'after ${backoff.inMilliseconds}ms');
      }

      err.requestOptions.extra['_retryCount'] = retries + 1;
      await Future.delayed(backoff);

      try {
        final response = await dio.request(
          err.requestOptions.path,
          options: Options(
            method: err.requestOptions.method,
            headers: err.requestOptions.headers,
            extra: err.requestOptions.extra,
            responseType: err.requestOptions.responseType,
          ),
          data: err.requestOptions.data,
          queryParameters: err.requestOptions.queryParameters,
        );
        return handler.resolve(response);
      } catch (_) {
        // Fall through to error handler
      }
    }

    handler.next(err);
  }
}
