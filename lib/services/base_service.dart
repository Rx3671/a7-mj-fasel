import 'package:dio/dio.dart';
import 'package:dio/io.dart'; // Required for IOHttpClientAdapter
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/foundation.dart';
import 'dart:io' show Platform, Directory;
import 'package:fasel_plus/services/network_client.dart';
import 'package:fasel_plus/core/utils/app_paths.dart';
import 'package:fasel_plus/services/resilient_cookie_jar.dart';

/// Base service class that provides shared Dio instance and cookie management.
/// All other services extend this class.
class BaseService {
  static const String baseUrl = String.fromEnvironment(
    'BASE_URL',
    defaultValue: 'https://www.faselplus.ac',
  );

  static late final CookieJar _sharedCookieJar;
  static late final Dio _sharedDio;
  static late final NetworkClient _sharedClient;
  static bool _isInitialized = false;

  static Future<void> init() async {
    if (_isInitialized) return;

    if (!kIsWeb) {
      try {
        _sharedCookieJar = ResilientCookieJar(
          PersistCookieJar(
            ignoreExpires: true,
            storage: FileStorage(await _cookieDirPath()),
          ),
        );
      } catch (error) {
        debugPrint(
          '[BaseService] Cookie persistence unavailable '
          '(${error.runtimeType}); using in-memory cookies.',
        );
        _sharedCookieJar = CookieJar(ignoreExpires: true);
      }
    } else {
      _sharedCookieJar = CookieJar();
    }

    _sharedDio = _initDio();
    _sharedClient = NetworkClient();
    _isInitialized = true;
  }

  /// Cookie folder selected by an actual write probe, not just directory
  /// creation. If it becomes inaccessible later, [ResilientCookieJar] falls
  /// back to its in-memory store without failing the HTTP request.
  static Future<String> _cookieDirPath() async {
    final base = await AppPaths.writableBase();
    final dir = Directory('${base.path}${Platform.pathSeparator}.cookies');
    await AppPaths.ensureWritableDirectory(dir);
    debugPrint('Cookie directory initialized (${dir.path}).');
    return dir.path;
  }

  /// Flag key used in request `extra` to indicate a full HTML page fetch.
  /// When set, the interceptor strips `X-Requested-With` to prevent the
  /// server from returning a stripped AJAX response.
  static const String htmlPageFlag = '_htmlPage';

  /// Catalogue pages can take longer to render than API responses.
  /// This longer timeout is opted into by PageService only.
  static const Duration pageHtmlReceiveTimeout = Duration(seconds: 30);

  /// Creates [Options] suitable for fetching a full HTML page.
  /// Strips `X-Requested-With` via interceptor and sets browser-like headers.
  static Options htmlPageOptions({String? referer, Duration? receiveTimeout}) {
    return Options(
      responseType: ResponseType.plain,
      receiveTimeout: receiveTimeout,
      headers: {
        'Accept': 'text/html,application/xhtml+xml;q=0.9,*/*;q=0.8',
        'Referer': referer ?? baseUrl,
        'Accept-Language': 'ar,en-US;q=0.9,en;q=0.8',
        'Sec-Fetch-Dest': 'document',
        'Sec-Fetch-Mode': 'navigate',
        'Sec-Fetch-Site': 'same-origin',
        'Sec-Fetch-User': '?1',
        'Upgrade-Insecure-Requests': '1',
      },
      extra: {htmlPageFlag: true},
    );
  }

  static String get userAgent {
    if (kIsWeb) {
      return 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
    }

    try {
      if (Platform.isIOS || Platform.isMacOS) {
        // نستخدم User-Agent الخاص بـ Mac OS Desktop دائماً لأجهزة أبل (iOS & Mac)
        // السبب: هذا يضمن أن موقع فاصل إعلاني يرسل لنا (نسخة سطح المكتب) التي تحتوي على روابط الـ M3U8 بنفس الهيكلية التي ندعمها،
        // وفي نفس الوقت يتطابق مع بصمة الحماية الخاصة بـ Cloudflare لأجهزة أبل (بصمة Safari/WebKit).

        // جلب الإصدار الحقيقي للجهاز (مثل 17.1.2) وإرفاقه داخل النسخة لكي لا يتم حظرنا من موقع فاصل بسبب تغيير الـ Fingerprint العشوائي
        String safariVer = '17.0';
        final match =
            RegExp(
              r'Version\s+([\d\.]+)',
            ).firstMatch(Platform.operatingSystemVersion) ??
            RegExp(r'([\d\.]+)').firstMatch(Platform.operatingSystemVersion);
        if (match != null) {
          safariVer = match.group(1)!;
        }

        return 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/$safariVer Safari/605.1.15';
      }
      if (Platform.isAndroid) {
        // استخدام إصدار أندرويد الحقيقي ولكن لنسخة سطح المكتب إذا أمكن، أو نتركه كمتصفح Chrome متقدم
        String osVer = '13';
        final match = RegExp(
          r'(\d+)',
        ).firstMatch(Platform.operatingSystemVersion);
        if (match != null) osVer = match.group(0)!;
        return 'Mozilla/5.0 (Linux; Android $osVer; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
      }
    } catch (_) {}

    return 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
  }

  static Dio _initDio() {
    final d = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(
          seconds: 8,
        ), // Snappier connection timeout
        receiveTimeout: const Duration(seconds: 15),
        sendTimeout: const Duration(seconds: 8),
        headers: {
          'User-Agent': userAgent,
          'Connection': 'keep-alive', // Hint for persistence
        },
        contentType: Headers.formUrlEncodedContentType,
        validateStatus: (status) {
          return status != null && status < 500;
        },
      ),
    );

    // Optimized HttpClient Adapter for persistence (IO only)
    if (!kIsWeb) {
      // ignore: deprecated_member_use
      (d.httpClientAdapter as IOHttpClientAdapter).onHttpClientCreate =
          (client) {
            client.idleTimeout = const Duration(seconds: 15);
            client.connectionTimeout = const Duration(seconds: 8);
            return client;
          };
    }

    d.interceptors.add(CookieManager(_sharedCookieJar));

    // Interceptor: strip X-Requested-With for full HTML page requests
    d.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.extra[htmlPageFlag] == true) {
            options.headers.remove('X-Requested-With');
            options.headers.remove('x-requested-with');
          }
          options.extra['retryCount'] ??= 0;
          handler.next(options);
        },
        onError: (DioException e, handler) async {
          final int retries = e.requestOptions.extra['retryCount'] as int? ?? 0;
          final bool isTransient =
              e.type == DioExceptionType.connectionTimeout ||
              e.type == DioExceptionType.receiveTimeout ||
              e.type == DioExceptionType.sendTimeout ||
              e.type == DioExceptionType.connectionError ||
              (e.response?.statusCode != null &&
                  (e.response!.statusCode! == 502 ||
                      e.response!.statusCode! == 503 ||
                      e.response!.statusCode! == 504));

          // POST requests can have completed server-side before a timeout, so
          // replaying them may duplicate logins or other mutations. Only retry
          // reads; the original RequestOptions retain per-request headers,
          // cancellation, redirects and timeout settings on each attempt.
          final method = e.requestOptions.method.toUpperCase();
          final canReplay = method == 'GET' || method == 'HEAD';
          if (canReplay &&
              isTransient &&
              retries < 2 &&
              e.requestOptions.cancelToken?.isCancelled != true) {
            debugPrint(
              'Transient error [${e.type}]. Retrying (attempt ${retries + 1}/2)...',
            );
            await Future.delayed(Duration(milliseconds: 500 * (1 << retries)));
            if (e.requestOptions.cancelToken?.isCancelled == true) {
              return handler.next(e);
            }
            try {
              final retryOptions = e.requestOptions.copyWith(
                extra: {...e.requestOptions.extra, 'retryCount': retries + 1},
              );
              return handler.resolve(await d.fetch<dynamic>(retryOptions));
            } on DioException catch (retryError) {
              return handler.next(retryError);
            }
          }
          return handler.next(e);
        },
      ),
    );

    if (kDebugMode) {
      d.interceptors.add(
        LogInterceptor(
          request: true,
          requestHeader: false,
          requestBody: false,
          responseHeader: false,
          responseBody: false,
          error: true,
        ),
      );
    }
    return d;
  }

  // Instance getters for subclasses
  Dio get dio => _sharedDio;
  CookieJar get cookieJar => _sharedCookieJar;
  NetworkClient get client => _sharedClient;
  NetworkClient get fastNet => _sharedClient;
}
