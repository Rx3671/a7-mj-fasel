import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/utils/api_cache.dart';
import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/services/hidden_webview/hidden_webview_bridge.dart';
import 'package:fasel_plus/services/mirror_quality_extractor.dart';
import 'package:fasel_plus/services/shooflive_packed_stream_extractor.dart';
import 'package:flutter/foundation.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:shared_preferences/shared_preferences.dart';

/// Public Shooflive series archives that are not the foreign-series archive.
///
/// The archive pages are server-rendered HTML; each home category is loaded
/// lazily as its section enters view, rather than scraping every archive at
/// application startup.
enum ShoofliveSeriesCategory {
  arabic('arabic-series', 'عربية'),
  turkish('turkish-series', 'تركية مترجمة'),
  asian('asian-series', 'آسيوية'),
  dubbed('dubbed-series', 'مدبلجة'),
  short('short-series', 'قصيرة'),
  ramadan2026('ramadan-series-2026', 'رمضان 2026');

  const ShoofliveSeriesCategory(this.slug, this.label);

  final String slug;
  final String label;

  String get path => '/$slug/';
}

/// One direct media stream resolved from an episode's published player.
class ShoofliveServer {
  const ShoofliveServer({
    required this.name,
    required this.url,
    this.headers = const {},
    this.qualities = const {},
  });

  final String name;
  final String url;
  final Map<String, String> headers;

  /// Resolved HLS variants (or provider-declared MP4 renditions), held only
  /// for the current episode. These are URLs, not downloaded video segments.
  final Map<String, String> qualities;
}

enum ShooflivePlaybackStatus {
  ready,
  invalidEpisodeUrl,
  sourceUnavailable,
  sourceRejected,
  noPublishedPlayers,
  providersUnavailable,
}

/// Typed outcome for distinguishing a source rejection, empty server page, or
/// transient source/provider failure.
class ShooflivePlaybackResult {
  const ShooflivePlaybackResult({
    required this.status,
    this.servers = const [],
  });

  final ShooflivePlaybackStatus status;
  final List<ShoofliveServer> servers;

  bool get isReady =>
      status == ShooflivePlaybackStatus.ready && servers.isNotEmpty;
}

sealed class _PlaybackPageReadResult {
  const _PlaybackPageReadResult();
}

final class _PlaybackPageReadSuccess extends _PlaybackPageReadResult {
  const _PlaybackPageReadSuccess(this.page);

  final ({String body, Uri uri}) page;
}

final class _PlaybackPageReadUnavailable extends _PlaybackPageReadResult {
  const _PlaybackPageReadUnavailable();
}

final class _PlaybackPageReadRejected extends _PlaybackPageReadResult {
  const _PlaybackPageReadRejected();
}

class _PlaybackAccessRejected implements Exception {
  const _PlaybackAccessRejected();
}

/// Public catalogue adapter for Shooflive's Turkish series pages.
///
/// The target serves catalogue HTML; the wrapper publishes provider URLs in
/// JSON. Playback resolves each supported provider to a direct signed HTTPS
/// HLS playlist (or MP4), retaining the episode URL only as history identity.
class ShoofliveService {
  ShoofliveService({
    Dio? dio,
    Future<({String body, Uri uri})?> Function(Uri)? browserLoader,
  }) : _dio = dio ?? _createDio(),
       _browserLoader = browserLoader ?? _loadPlayerServerHtml;

  // Shooflive's current redirect center hands catalogue requests to rotating
  // worker subdomains. Legacy shooflive.watch links remain allowlisted below.
  static const String canonicalBaseUrl = 'https://shooflive.vip';
  static const String _resolvedOriginKey = 'shooflive_resolved_origin';
  static const String _homeFeaturedCacheKey = 'shooflive|home|featured';
  static const Duration _detailsTtl = Duration(minutes: 10);
  static const Duration _detailsRequestTimeout = Duration(seconds: 20);
  static const Duration _timeout = Duration(seconds: 18);
  static const Duration _browserFallbackBackoff = Duration(seconds: 12);
  static const int _maxRedirectHops = 8;

  String _baseUrl = canonicalBaseUrl;
  Future<void>? _originInitialization;
  String get baseUrl => _baseUrl;

  final Dio _dio;
  final Future<({String body, Uri uri})?> Function(Uri) _browserLoader;
  final Map<String, Future<({String body, Uri uri})?>>
  _browserFallbackInFlight = {};
  final Map<String, DateTime> _browserFallbackUnavailableUntil = {};

  /// Rechecks the public catalogue origin over HTTP once on every process
  /// launch. A previously verified origin remains usable while the probe runs; only a
  /// successful final document from an approved Shooflive host can replace it.
  Future<void> initializeSourceOrigin() =>
      _originInitialization ??= _refreshSourceOrigin();

  Future<void> _refreshSourceOrigin() async {
    var current = Uri.parse(canonicalBaseUrl);
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = _validatedOrigin(prefs.getString(_resolvedOriginKey));
      if (cached != null) _baseUrl = cached;

      for (var hop = 0; hop < _maxRedirectHops; hop++) {
        if (!isShoofliveUrl(current)) return;
        final response = await _dio.get<String>(
          current
              .replace(path: '/turkish-series/', query: null, fragment: null)
              .toString(),
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: false,
            receiveTimeout: const Duration(seconds: 8),
          ),
        );
        final title = html_parser
            .parse(response.data ?? '')
            .querySelector('title')
            ?.text
            .trim();
        final challenge = RegExp(
          r'just a moment|checking your browser|verify you are human',
          caseSensitive: false,
        ).hasMatch(title ?? '');
        if (response.statusCode == 200 &&
            response.data?.isNotEmpty == true &&
            !challenge &&
            isShoofliveUrl(current)) {
          final resolved = current.origin;
          if (resolved != cached) {
            _baseUrl = resolved;
            await prefs.setString(_resolvedOriginKey, resolved);
          }
          return;
        }
        final location = response.headers.value('location');
        if (response.statusCode == null ||
            response.statusCode! < 300 ||
            response.statusCode! >= 400 ||
            location == null) {
          return;
        }
        final destination = current.resolve(location);
        if (!isShoofliveUrl(destination)) return;
        current = _canonicalizeShoofliveRedirect(destination);
        // Do not persist a redirect target until its final HTML response has
        // succeeded. A broken worker certificate must not become sticky.
      }
    } on DioException catch (error) {
      // Origin discovery is an ordinary HTTP request. A transport failure keeps
      // the last known-good origin and never opens the hidden browser.
      if (kDebugMode) {
        debugPrint(
          '[ShoofLive] Origin probe failed type=${error.type.name} '
          'cause=${error.error?.runtimeType ?? 'none'} '
          'status=${error.response?.statusCode ?? 'none'}',
        );
      }
      // A transient native failure must not erase the last verified origin.
    } catch (error) {
      if (kDebugMode) {
        debugPrint(
          '[ShoofLive] Origin probe failed cause=${error.runtimeType}',
        );
      }
      // Keep the last verified/canonical origin and do not block startup.
    }
  }

  static String? _validatedOrigin(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        uri.path.isNotEmpty && uri.path != '/' ||
        uri.hasQuery ||
        uri.hasFragment ||
        !isShoofliveUrl(uri)) {
      return null;
    }
    return uri.origin;
  }

  static Future<({String body, Uri uri})?> _loadPlayerServerHtml(
    Uri requested,
  ) async {
    if (!_isSafePublicProviderUri(requested) ||
        !HiddenWebViewBridge.isSupported) {
      return null;
    }
    final document = await HiddenWebViewBridge.instance.grabDocument(
      requested.toString(),
      timeout: const Duration(seconds: 30),
    );
    final landed = document?.url;
    final body = document?.html;
    if (landed == null ||
        !_isSafePublicProviderUri(landed) ||
        body == null ||
        body.trim().isEmpty ||
        _isVerificationPage(body)) {
      return null;
    }
    // Browser-backed HTML is restricted to a public player-server page after
    // its ordinary HTTP request failed. Other ShoofLive requests never use it.
    return (body: body, uri: landed);
  }

  Future<({String body, Uri uri})?> _readHtml(
    Uri uri, {
    bool rejectPlaybackAccessDenied = false,
    Duration? requestTimeout,
  }) async {
    await initializeSourceOrigin();
    if (!isShoofliveUrl(uri)) return null;
    // Saved cards can point at the canonical host or a worker from a previous
    // launch. Keep their path, but route them through the freshly verified host.
    final activeOrigin = Uri.parse(baseUrl);
    final canonicalOrigin = Uri.parse(canonicalBaseUrl);
    var current = uri.host == activeOrigin.host
        ? uri
        : uri.replace(host: activeOrigin.host);
    var triedCanonicalOrigin =
        current.host.toLowerCase() == canonicalOrigin.host.toLowerCase();
    for (var attempt = 0; attempt < _maxRedirectHops; attempt++) {
      final requestStopwatch = Stopwatch()..start();
      try {
        final response = await _dio.get<String>(
          current.toString(),
          options: Options(
            connectTimeout: requestTimeout,
            receiveTimeout: requestTimeout,
            sendTimeout: requestTimeout,
            headers: {'Referer': '$baseUrl/turkish-series/'},
            responseType: ResponseType.plain,
            followRedirects: false,
          ),
        );
        requestStopwatch.stop();
        if (kDebugMode) {
          final location = response.headers.value('location');
          final redirect = location == null
              ? null
              : _canonicalizeShoofliveRedirect(current.resolve(location));
          final redirectSummary = redirect == null
              ? ''
              : ' redirect=${redirect.host}${redirect.path}';
          final responseLabel = redirect == null ? 'HTTP' : 'HTTP redirect';
          debugPrint(
            '[ShoofLive] $responseLabel ${response.statusCode} '
            '${current.host}${current.path} '
            '${requestStopwatch.elapsedMilliseconds}ms '
            'encoding=${response.headers.value('content-encoding') ?? 'identity'} '
            'contentLength=${response.headers.value('content-length') ?? 'unknown'} '
            'decodedChars=${response.data?.length ?? 0}$redirectSummary',
          );
        }
        if (response.statusCode == 200) {
          final body = response.data;
          if (body == null || body.trim().isEmpty) return null;
          if (_isVerificationPage(body)) {
            throw StateError('ShoofLive returned a verification page.');
          }
          if (_normalizedRoutePath(uri.path) != '/' &&
              _normalizedRoutePath(current.path) == '/') {
            throw StateError('ShoofLive redirected a page to its home page.');
          }
          await _adoptResolvedOrigin(current);
          return (body: body, uri: current);
        }
        final location = response.headers.value('location');
        if (response.statusCode != null &&
            response.statusCode! >= 300 &&
            response.statusCode! < 400 &&
            location != null) {
          final redirected = current.resolve(location);
          if (!isShoofliveUrl(redirected)) {
            throw StateError('Shooflive redirected outside its approved hosts');
          }
          // The redirect center currently emits //archive/ on worker hosts.
          // That path can bounce the browser to the site's root. Correct only
          // duplicate *leading* slashes after validating the destination;
          // never rewrite a genuine redirect to / or change its host/query.
          current = _canonicalizeShoofliveRedirect(redirected);
          // Adopt the worker only after the final document succeeds.
          continue;
        }
        if (rejectPlaybackAccessDenied &&
            (response.statusCode == 401 || response.statusCode == 403)) {
          throw const _PlaybackAccessRejected();
        }
        return null;
      } on DioException catch (error) {
        requestStopwatch.stop();
        final isTlsHandshakeFailure = _isTlsHandshakeFailure(error);
        if (kDebugMode) {
          // Throwable messages may contain signed query strings or headers.
          // Only report the safe exception type and elapsed duration.
          debugPrint(
            '[ShoofLive] HTTP failed ${current.host}${current.path} '
            '${requestStopwatch.elapsedMilliseconds}ms '
            'type=${error.type.name} '
            'cause=${error.error?.runtimeType ?? 'none'} '
            'status=${error.response?.statusCode ?? 'none'}',
          );
        }
        final isConnectionFailure =
            error.type == DioExceptionType.connectionError ||
            error.type == DioExceptionType.unknown;
        final isServerFailure = (error.response?.statusCode ?? 0) >= 500;
        final canRetryCanonicalOrigin =
            !isTlsHandshakeFailure &&
            !triedCanonicalOrigin &&
            current.host.toLowerCase() != canonicalOrigin.host.toLowerCase() &&
            (isConnectionFailure || isServerFailure);
        if (canRetryCanonicalOrigin) {
          // A persisted ShoofLive worker may have gone stale since the last
          // verified redirect. Retry this exact path once at the canonical
          // origin; it may direct us to a newer worker. Never spin on origin
          // errors or route unrelated hosts through this fallback.
          triedCanonicalOrigin = true;
          current = current.replace(
            scheme: canonicalOrigin.scheme,
            host: canonicalOrigin.host,
          );
          continue;
        }
        // Catalogue, search, detail, and episode pages use HTTP only. The
        // player-server resolver has a narrowly scoped WebView extraction path.
        rethrow;
      }
    }
    throw StateError('Shooflive redirected too many times');
  }

  /// Reads the ShoofLive episode/server page over HTTP. WebView is reserved for
  /// a provider page after its published player-server URL has been discovered.
  Future<_PlaybackPageReadResult> _readPlaybackHtml(Uri uri) async {
    try {
      final page = await _readHtml(uri, rejectPlaybackAccessDenied: true);
      return page == null
          ? const _PlaybackPageReadUnavailable()
          : _PlaybackPageReadSuccess(page);
    } on _PlaybackAccessRejected {
      return const _PlaybackPageReadRejected();
    } on DioException catch (error) {
      if (error.response?.statusCode == 401 ||
          error.response?.statusCode == 403) {
        return const _PlaybackPageReadRejected();
      }
      return const _PlaybackPageReadUnavailable();
    } on StateError {
      return const _PlaybackPageReadRejected();
    }
  }

  /// Reads an allowlisted ShoofLive page path through the shared origin
  /// resolver, for catalogue screens that need the same rotating worker.
  Future<({String body, Uri uri})?> fetchPublicHtmlPath(
    String path, {
    Duration? requestTimeout,
  }) async {
    final relative = Uri.tryParse(path);
    if (relative == null ||
        !path.startsWith('/') ||
        relative.hasScheme ||
        relative.hasAuthority) {
      return null;
    }
    await initializeSourceOrigin();
    final requested = Uri.parse(baseUrl).resolveUri(relative);
    if (!isShoofliveUrl(requested)) return null;
    return _readHtml(requested, requestTimeout: requestTimeout);
  }

  Future<void> _adoptResolvedOrigin(Uri uri) async {
    if (!isShoofliveUrl(uri)) return;
    final origin = uri.origin;
    if (_baseUrl == origin) return;
    _baseUrl = origin;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_resolvedOriginKey, origin);
    } catch (_) {
      // Origin adoption remains useful in-memory when storage is unavailable.
    }
  }

  /// A browser document is permitted only as a JS-rendered player page, never
  /// for catalogue, search, details, or the episode/server list itself.
  bool _isUsablePlayerServerPage(({String body, Uri uri})? page) =>
      page != null &&
      page.body.trim().isNotEmpty &&
      !_isVerificationPage(page.body) &&
      _isSafePublicProviderUri(page.uri);

  /// Shares concurrent player-page probes and suppresses repeated failures.
  Future<({String body, Uri uri})?> _loadPlayerServerFallback(
    Uri requested,
  ) async {
    if (!_isSafePublicProviderUri(requested)) return null;
    final host = requested.host.toLowerCase();
    final unavailableUntil = _browserFallbackUnavailableUntil[host];
    if (unavailableUntil != null) {
      if (DateTime.now().isBefore(unavailableUntil)) return null;
      _browserFallbackUnavailableUntil.remove(host);
    }

    final inFlight = _browserFallbackInFlight[host];
    if (inFlight != null) {
      final probePage = await inFlight.catchError((Object _) => null);
      if (!_isUsablePlayerServerPage(probePage)) return null;
      if (probePage!.uri == requested) return probePage;
      try {
        final page = await _browserLoader(requested);
        return _isUsablePlayerServerPage(page) ? page : null;
      } catch (_) {
        return null;
      }
    }

    late final Future<({String body, Uri uri})?> load;
    try {
      load = _browserLoader(requested);
    } catch (_) {
      _browserFallbackUnavailableUntil[host] = DateTime.now().add(
        _browserFallbackBackoff,
      );
      return null;
    }
    _browserFallbackInFlight[host] = load;
    try {
      final page = await load;
      if (!_isUsablePlayerServerPage(page)) {
        _browserFallbackUnavailableUntil[host] = DateTime.now().add(
          _browserFallbackBackoff,
        );
        debugPrint(
          '[ShoofLive] Player server browser extraction unavailable for $host; '
          'suppressing duplicate probes briefly.',
        );
        return null;
      }
      _browserFallbackUnavailableUntil.remove(host);
      return page;
    } catch (_) {
      _browserFallbackUnavailableUntil[host] = DateTime.now().add(
        _browserFallbackBackoff,
      );
      debugPrint(
        '[ShoofLive] Player server browser extraction failed for $host; '
        'suppressing duplicate probes briefly.',
      );
      return null;
    } finally {
      if (identical(_browserFallbackInFlight[host], load)) {
        _browserFallbackInFlight.remove(host);
      }
    }
  }

  static bool _canUsePlayerServerBrowserFallback(DioException error) {
    if (error.response?.statusCode != null) return false;
    return error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.unknown ||
        _isTlsHandshakeFailure(error);
  }

  static Dio _createDio() {
    final dio = Dio(
      BaseOptions(
        baseUrl: canonicalBaseUrl,
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: _timeout,
        sendTimeout: const Duration(seconds: 8),
        responseType: ResponseType.plain,
        headers: {
          'Accept': 'text/html,application/xhtml+xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'ar,en-US;q=0.9,en;q=0.8',
          'User-Agent': BaseService.userAgent,
          'Connection': 'keep-alive',
          'Sec-Fetch-Dest': 'document',
          'Sec-Fetch-Mode': 'navigate',
          'Sec-Fetch-Site': 'same-origin',
          'Sec-Fetch-User': '?1',
          'Upgrade-Insecure-Requests': '1',
        },
        validateStatus: (status) =>
            status != null && status >= 200 && status < 400,
      ),
    );
    if (!kIsWeb) {
      // Match FaselPlus' proven dart:io transport. In particular this preserves
      // the app-wide HttpOverrides policy instead of bypassing it with a
      // platform-native adapter that rejected ShoofLive's worker certificate.
      // ignore: deprecated_member_use
      (dio.httpClientAdapter as IOHttpClientAdapter).onHttpClientCreate =
          (client) {
            client.idleTimeout = const Duration(seconds: 15);
            client.connectionTimeout = const Duration(seconds: 8);
            return client;
          };
    }
    return dio;
  }

  /// Preserves the existing translated-Turkish entry point.
  Future<List<Movie>> fetchTurkishSeries({int page = 1}) =>
      fetchSeriesCategory(ShoofliveSeriesCategory.turkish, page: page);

  void invalidateSeriesCategoryCache({ShoofliveSeriesCategory? category}) {
    final prefix = 'shooflive-series:${identityHashCode(this)}:';
    ApiCache.instance.invalidatePrefix(
      category == null ? prefix : '$prefix${category.slug}:',
    );
  }

  /// Loads a single page from one explicitly non-foreign archive.
  ///
  /// Each category remains an independent request and uses the existing
  /// short-lived cache to coalesce repeated loads and keep UI navigation light.
  Future<List<Movie>> fetchSeriesCategory(
    ShoofliveSeriesCategory category, {
    int page = 1,
  }) async {
    if (page < 1) return const [];
    return ApiCache.instance.load(
      'shooflive-series:${identityHashCode(this)}:${category.slug}:$page',
      ApiCache.catalogueTtl,
      () async {
        final path = page == 1 ? category.path : '${category.path}page/$page/';
        final uri = Uri.parse('$baseUrl$path');
        final fetched = await _readHtml(uri);
        if (fetched == null) {
          throw StateError('ShoofLive category page was unavailable.');
        }
        final expectedPath = _normalizedRoutePath(path);
        final landedPath = _normalizedRoutePath(fetched.uri.path);
        if (landedPath != expectedPath) {
          if (kDebugMode) {
            debugPrint(
              '[ShoofLive] Archive route mismatch: expected $expectedPath, '
              'landed ${fetched.uri.host}${fetched.uri.path}.',
            );
          }
          throw StateError(
            'ShoofLive redirected to an unrelated archive page.',
          );
        }
        final identityBaseUri = isShoofliveUrl(fetched.uri) ? null : uri;
        final parseStopwatch = Stopwatch()..start();
        final items = category == ShoofliveSeriesCategory.turkish
            ? parseTurkishSeriesPage(
                fetched.body,
                pageUri: fetched.uri,
                identityBaseUri: identityBaseUri,
              )
            : parseSeriesCategoryPage(
                fetched.body,
                pageUri: fetched.uri,
                category: category,
                identityBaseUri: identityBaseUri,
              );
        parseStopwatch.stop();
        if (kDebugMode) {
          debugPrint(
            '[ShoofLive] Parsed ${category.slug}: '
            '${parseStopwatch.elapsedMilliseconds}ms, '
            '${fetched.body.length} chars, ${items.length} cards.',
          );
        }
        if (items.isEmpty && !_hasRecognizedArchiveDocument(fetched.body)) {
          throw StateError('ShoofLive category markup was not recognized.');
        }
        return items;
      },
    );
  }

  /// Searches Shooflive's public server-rendered search page (`/?s=query`).
  /// The observed search page has no usable next-page link or page parameter,
  /// so only page one is exposed until the site publishes pagination evidence.
  Future<List<Movie>> search(String query, {int page = 1}) async {
    final exact = query.trim();
    if (exact.isEmpty || page != 1) return const [];
    final uri = Uri.parse(
      baseUrl,
    ).replace(path: '/', queryParameters: {'s': exact}, fragment: null);
    final fetched = await _readHtml(uri);
    if (fetched == null) {
      throw StateError('ShoofLive search page was unavailable.');
    }
    final results = parseSearchPage(fetched.body, pageUri: fetched.uri);
    if (results.isEmpty && !_hasExplicitEmptyState(fetched.body)) {
      throw StateError('ShoofLive search markup was not recognized.');
    }
    return results;
  }

  /// Loads Shooflive's homepage hero cards from server-rendered markup.
  /// This request does not fall back to WebView, so page scripts never run.
  Future<List<FeaturedContent>> fetchHomeFeaturedContent() =>
      ApiCache.instance.load(
        _homeFeaturedCacheKey,
        ApiCache.catalogueTtl,
        _fetchHomeFeaturedContent,
      );

  Future<List<FeaturedContent>> _fetchHomeFeaturedContent() async {
    final page = await _readHtml(Uri.parse(baseUrl));
    if (page == null || !isShoofliveUrl(page.uri)) {
      throw StateError('ShoofLive home page was unavailable.');
    }
    final featured = parseHomeFeaturedContent(page.body, pageUri: page.uri);
    if (featured.isEmpty && !_hasRecognizedHomeFeaturedMarkup(page.body)) {
      throw StateError('ShoofLive home markup was not recognized.');
    }
    return featured;
  }

  /// Loads a Shooflive series page. Turkish-subtitled cards retain the
  /// existing translated-only episode rule; other non-foreign categories may
  /// publish Arabic-original or dubbed episode titles instead.
  Future<ContentDetails?> fetchSeriesDetails(
    String url, {
    String? sourceCategory,
  }) {
    final uri = Uri.tryParse(url);
    if (uri == null || !isShoofliveUrl(uri)) {
      return Future<ContentDetails?>.value(null);
    }
    final cacheKey =
        'shooflive|details|${identityHashCode(this)}|'
        '${sourceCategory ?? 'default'}|$uri';
    return ApiCache.instance.load<ContentDetails?>(
      cacheKey,
      _detailsTtl,
      () async {
        final page = await _readHtml(
          uri,
          requestTimeout: _detailsRequestTimeout,
        );
        if (page == null) return null;
        final parseStopwatch = Stopwatch()..start();
        final details = parseSeriesDetails(
          page.body,
          pageUri: page.uri,
          identityBaseUri: isShoofliveUrl(page.uri) ? null : uri,
          requireTranslatedEpisodes:
              sourceCategory == ShoofliveSeriesCategory.turkish.slug,
        );
        parseStopwatch.stop();
        if (kDebugMode) {
          debugPrint(
            '[ShoofLive] Parsed details: '
            '${parseStopwatch.elapsedMilliseconds}ms, '
            '${page.body.length} chars, '
            '${details?.episodes.length ?? 0} episodes.',
          );
        }
        return details;
      },
    );
  }

  /// Resolves the episode iframe and bounded HTTPS provider chain to direct
  /// media. Provider destinations must be public HTTPS hosts.
  /// [onProgress] receives immutable, deduplicated snapshots as providers
  /// finish, before optional HLS master hydration; later snapshots can insert
  /// an earlier published provider or update its fixed quality variants.
  /// These signed links must remain in memory for the active playback route.
  Future<List<ShoofliveServer>> fetchPlaybackServers(
    String url, {
    void Function(List<ShoofliveServer> servers)? onProgress,
  }) async =>
      (await resolvePlaybackServers(url, onProgress: onProgress)).servers;

  /// Same resolution flow as [fetchPlaybackServers], with enough status detail
  /// for the UI to distinguish an empty player page from source/provider failure.
  Future<ShooflivePlaybackResult> resolvePlaybackServers(
    String url, {
    void Function(List<ShoofliveServer> servers)? onProgress,
  }) async {
    final input = Uri.tryParse(url);
    if (input == null || !isShoofliveUrl(input)) {
      return const ShooflivePlaybackResult(
        status: ShooflivePlaybackStatus.invalidEpisodeUrl,
      );
    }
    final episodeUri = _episodePageUri(input);
    var pageRead = await _readPlaybackHtml(episodeUri);
    late ({String body, Uri uri}) page;
    switch (pageRead) {
      case _PlaybackPageReadSuccess(page: final loadedPage):
        page = loadedPage;
      case _PlaybackPageReadUnavailable():
        return const ShooflivePlaybackResult(
          status: ShooflivePlaybackStatus.sourceUnavailable,
        );
      case _PlaybackPageReadRejected():
        return const ShooflivePlaybackResult(
          status: ShooflivePlaybackStatus.sourceRejected,
        );
    }
    var players = parsePlaybackServers(page.body, pageUri: page.uri);
    if (players.isEmpty) {
      pageRead = await _readPlaybackHtml(_serverUri(episodeUri));
      switch (pageRead) {
        case _PlaybackPageReadSuccess(page: final loadedPage):
          page = loadedPage;
        case _PlaybackPageReadUnavailable():
          return const ShooflivePlaybackResult(
            status: ShooflivePlaybackStatus.sourceUnavailable,
          );
        case _PlaybackPageReadRejected():
          return const ShooflivePlaybackResult(
            status: ShooflivePlaybackStatus.sourceRejected,
          );
      }
      players = parsePlaybackServers(page.body, pageUri: page.uri);
      if (players.isEmpty) {
        return const ShooflivePlaybackResult(
          status: ShooflivePlaybackStatus.noPublishedPlayers,
        );
      }
    }

    final pageUri = page.uri;
    final streams = <ShoofliveServer>[];
    final completed = <int, List<ShoofliveServer>>{};
    var nextOrder = 0;
    void publish() {
      if (onProgress == null) return;
      final seen = <String>{};
      final snapshot = <ShoofliveServer>[];
      for (final index in completed.keys.toList()..sort()) {
        for (final server in completed[index]!) {
          if (seen.add('${server.name}\u0000${server.url}')) {
            snapshot.add(server);
          }
        }
      }
      if (snapshot.isNotEmpty) {
        try {
          onProgress(List.unmodifiable(snapshot));
        } catch (_) {
          // An observer cannot invalidate other public provider results.
        }
      }
    }

    final pending = Queue<({ShoofliveServer server, Uri referer})>();
    pending.addAll(players.map((server) => (server: server, referer: pageUri)));
    final visited = <String>{};
    while (pending.isNotEmpty && visited.length < 12) {
      final batch =
          <
            Future<
              ({
                List<ShoofliveServer> streams,
                List<({ShoofliveServer server, Uri referer})> children,
              })
            >
          >[];
      final batchOrders = <int>[];
      while (pending.isNotEmpty && batch.length < 3 && visited.length < 12) {
        final item = pending.removeFirst();
        final playerUri = Uri.tryParse(item.server.url);
        if (playerUri == null) continue;
        if (_isDirectMediaUri(playerUri)) {
          batchOrders.add(nextOrder++);
          batch.add(
            Future.value((
              streams: <ShoofliveServer>[
                ShoofliveServer(
                  name: item.server.name,
                  url: item.server.url,
                  headers: {'Referer': item.referer.toString()},
                ),
              ],
              children: <({ShoofliveServer server, Uri referer})>[],
            )),
          );
          continue;
        }
        if (!_isSafePublicProviderUri(playerUri) ||
            !visited.add(playerUri.toString())) {
          continue;
        }
        batchOrders.add(nextOrder++);
        batch.add(_resolveProvider(item.server, playerUri, item.referer));
      }
      // Each completion can start playback immediately. Future.wait still
      // preserves published order in the final server list and child queue.
      final observed =
          <
            Future<
              ({
                List<ShoofliveServer> streams,
                List<({ShoofliveServer server, Uri referer})> children,
              })
            >
          >[];
      for (var index = 0; index < batch.length; index++) {
        final order = batchOrders[index];
        observed.add(
          batch[index].then((result) {
            completed[order] = result.streams;
            if (result.streams.isNotEmpty) publish();
            return result;
          }),
        );
      }
      for (final result in await Future.wait(observed)) {
        streams.addAll(result.streams);
        pending.addAll(result.children);
      }
    }
    final seen = <String>{};
    final unique = streams
        .where((stream) => seen.add('${stream.name}\u0000${stream.url}'))
        .toList(growable: false);
    // Fetch small HLS masters in bounded batches. No media segments or
    // controllers are preloaded; the current route owns the signed URL lease.
    final ready = <ShoofliveServer>[];
    for (var start = 0; start < unique.length; start += 4) {
      ready.addAll(
        await Future.wait(unique.skip(start).take(4).map(_withHlsQualities)),
      );
    }
    final result = List<ShoofliveServer>.unmodifiable(ready);
    if (result.isNotEmpty && onProgress != null) {
      try {
        onProgress(result);
      } catch (_) {
        // Ignore observer failure; the resolved result remains available.
      }
    }
    return ShooflivePlaybackResult(
      status: result.isNotEmpty
          ? ShooflivePlaybackStatus.ready
          : ShooflivePlaybackStatus.providersUnavailable,
      servers: result,
    );
  }

  Future<
    ({
      List<ShoofliveServer> streams,
      List<({ShoofliveServer server, Uri referer})> children,
    })
  >
  _resolveProvider(ShoofliveServer player, Uri uri, Uri referer) async {
    final streams = <ShoofliveServer>[];
    final children = <({ShoofliveServer server, Uri referer})>[];
    ({String body, Uri uri})? page;
    try {
      page = await _readProviderHtml(uri, referer: referer);
    } on DioException catch (error) {
      if (!_canUsePlayerServerBrowserFallback(error)) {
        return (streams: streams, children: children);
      }
      page = await _loadPlayerServerFallback(uri);
    }
    if (page == null) return (streams: streams, children: children);
    final resolvedPage = page;

    try {
      final body = resolvedPage.body;
      final published = resolvedPage.uri.host == 'shooof.online'
          ? parseProviderServers(body, pageUri: resolvedPage.uri)
          : parsePlaybackServers(body, pageUri: resolvedPage.uri);
      children.addAll(
        published.map((server) => (server: server, referer: resolvedPage.uri)),
      );
      // The packed parser is expensive and relevant only to explicitly packed
      // scripts. Ordinary MP4/HLS embeds should not spawn an isolate per host.
      final packed = body.contains('eval(function(p,a,c,k,e,d)')
          ? await _parsePackedStreams(body)
          : const <String>[];
      for (final source in packed) {
        final media = Uri.tryParse(source);
        if (media != null && _isDirectMediaUri(media)) {
          streams.add(
            ShoofliveServer(
              name: player.name,
              url: media.toString(),
              headers: {'Referer': resolvedPage.uri.toString()},
            ),
          );
        }
      }
      if (streams.isNotEmpty) return (streams: streams, children: children);
      final candidates = <String, String>{};
      for (final entry in MirrorQualityExtractor.parse(
        body,
      ).qualities.entries) {
        final media = Uri.tryParse(entry.value);
        if (media != null && _isDirectMediaUri(media)) {
          candidates[entry.key] = media.toString();
        }
      }
      candidates.addAll(parseLabeledSources(body, pageUri: resolvedPage.uri));
      if (candidates.isNotEmpty) {
        final auto = candidates.remove('auto');
        final localizedAuto = candidates.remove('تلقائي');
        final main = auto ?? localizedAuto ?? candidates.values.first;
        candidates.removeWhere((_, value) => value == main);
        streams.add(
          ShoofliveServer(
            name: player.name,
            url: main,
            headers: {'Referer': resolvedPage.uri.toString()},
            qualities: Map.unmodifiable(candidates),
          ),
        );
      } else {
        streams.addAll(
          parseDirectStreams(body, pageUri: resolvedPage.uri).map(
            (source) => ShoofliveServer(
              name: player.name,
              url: source.url,
              headers: {'Referer': resolvedPage.uri.toString()},
            ),
          ),
        );
      }
    } on DioException {
      // One unavailable provider does not block other published players.
    }
    return (streams: streams, children: children);
  }

  Future<ShoofliveServer> _withHlsQualities(ShoofliveServer server) async {
    final url = Uri.tryParse(server.url);
    if (url == null ||
        !_isDirectMediaUri(url) ||
        !url.path.toLowerCase().endsWith('.m3u8')) {
      return server;
    }
    try {
      final requestStopwatch = Stopwatch()..start();
      final response = await _dio.get<String>(
        server.url,
        options: Options(
          responseType: ResponseType.plain,
          headers: server.headers,
          followRedirects: false,
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      requestStopwatch.stop();
      final manifest = response.data;
      if (kDebugMode) {
        debugPrint(
          '[ShoofLive] HLS master ${url.host}${url.path} '
          '${requestStopwatch.elapsedMilliseconds}ms '
          'status=${response.statusCode} '
          'encoding=${response.headers.value('content-encoding') ?? 'identity'} '
          'contentLength=${response.headers.value('content-length') ?? 'unknown'} '
          'decodedChars=${manifest?.length ?? 0}',
        );
      }
      if (response.statusCode != 200 ||
          manifest == null ||
          manifest.length > 100000 ||
          !manifest.trimLeft().startsWith('#EXTM3U')) {
        return server;
      }
      final parseStopwatch = Stopwatch()..start();
      final variants = parseHlsVariants(manifest, masterUri: url);
      parseStopwatch.stop();
      if (kDebugMode) {
        debugPrint(
          '[ShoofLive] Parsed HLS: ${variants.length} variants, '
          '${parseStopwatch.elapsedMicroseconds}µs.',
        );
      }
      return ShoofliveServer(
        name: server.name,
        url: server.url,
        headers: server.headers,
        qualities: Map.unmodifiable({...server.qualities, ...variants}),
      );
    } on DioException {
      // A signed master may be readable by the native player but not the
      // catalogue transport. Keep the master and let adaptive HLS work.
      return server;
    }
  }

  /// Reads HLS master renditions without requesting the video segments.
  /// Signed query parameters are inherited only for same-origin relative
  /// playlists that do not declare their own query string.
  static Map<String, String> parseHlsVariants(
    String manifest, {
    required Uri masterUri,
  }) {
    if (manifest.length > 100000 ||
        !manifest.trimLeft().startsWith('#EXTM3U')) {
      return const {};
    }
    final variants = <String, String>{};
    final lines = manifest.split(RegExp(r'\r?\n'));
    for (var i = 0; i < lines.length - 1 && variants.length < 8; i++) {
      final info = lines[i].trim();
      if (!info.startsWith('#EXT-X-STREAM-INF:')) continue;
      var next = i + 1;
      while (next < lines.length && lines[next].trim().isEmpty) {
        next++;
      }
      if (next == lines.length) continue;
      final path = lines[next].trim();
      if (path.startsWith('#') || path.isEmpty) continue;
      final height = RegExp(
        r'RESOLUTION=\d+x(\d+)',
        caseSensitive: false,
      ).firstMatch(info)?.group(1);
      final bandwidth = RegExp(
        r'BANDWIDTH=(\d+)',
        caseSensitive: false,
      ).firstMatch(info)?.group(1);
      final label = height != null
          ? '${height}p'
          : bandwidth != null
          ? '${(int.parse(bandwidth) / 1000000).toStringAsFixed(1)} Mbps'
          : 'جودة ${variants.length + 1}';
      var variant = masterUri.resolve(path);
      if (!_isDirectMediaUri(variant) ||
          !variant.path.toLowerCase().endsWith('.m3u8')) {
        continue;
      }
      if (!variant.hasQuery &&
          masterUri.hasQuery &&
          variant.host == masterUri.host &&
          variant.port == masterUri.port) {
        variant = variant.replace(query: masterUri.query);
      }
      variants.putIfAbsent(label, () => variant.toString());
    }
    return Map.unmodifiable(variants);
  }

  Future<({String body, Uri uri})?> _readProviderHtml(
    Uri requested, {
    required Uri referer,
  }) async {
    var current = requested;
    for (var attempt = 0; attempt < 5; attempt++) {
      if (!_isSafePublicProviderUri(current)) return null;
      final response = await _dio.get<String>(
        current.toString(),
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: false,
          headers: {'Referer': referer.toString()},
        ),
      );
      if (response.statusCode == 200) {
        final body = response.data;
        return body == null || body.isEmpty ? null : (body: body, uri: current);
      }
      final location = response.headers.value('location');
      if (response.statusCode == null ||
          response.statusCode! < 300 ||
          response.statusCode! >= 400 ||
          location == null) {
        return null;
      }
      current = current.resolve(location);
    }
    return null;
  }

  static List<ShoofliveServer> parsePlaybackServers(
    String body, {
    required Uri pageUri,
  }) {
    final document = html_parser.parse(body);
    final nodes = <dom.Element>[
      ...document.querySelectorAll(
        '.getEmbed .watch iframe[src], .getEmbed .watch iframe[data-src]',
      ),
      ...document.querySelectorAll(
        '.getEmbed iframe[src], .getEmbed iframe[data-src]',
      ),
      ...document.querySelectorAll(
        '.serversList iframe[src], .serversList iframe[data-src]',
      ),
      ...document.querySelectorAll('iframe[src], iframe[data-src]'),
    ];
    final seen = <String>{};
    final result = <ShoofliveServer>[];
    for (final node in nodes) {
      final raw = _firstNonEmpty([
        node.attributes['data-src'],
        node.attributes['src'],
        node.attributes['href'],
      ]);
      if (raw == null) continue;
      final playerUri = pageUri.resolve(raw);
      if (!_isSafeHttpsDestination(playerUri)) continue;
      final url = playerUri.replace(fragment: null).toString();
      if (!seen.add(url)) continue;
      final name = _firstNonEmpty([
        node.attributes['data-server'],
        node.attributes['title'],
        node.attributes['aria-label'],
        node.text,
      ])?.replaceFirst(RegExp(r'^إعلان\s*'), '');
      result.add(
        ShoofliveServer(name: name ?? 'الخادم ${result.length + 1}', url: url),
      );
    }
    return List.unmodifiable(result);
  }

  static Future<List<String>> _parsePackedStreams(String body) async {
    if (kIsWeb) return ShooflivePackedStreamExtractor.parse(body);
    try {
      return await Isolate.run(
        () => ShooflivePackedStreamExtractor.parse(body),
      ).timeout(const Duration(seconds: 5), onTimeout: () => const []);
    } catch (_) {
      // Isolates are not available on every target. The parser is bounded.
      return ShooflivePackedStreamExtractor.parse(body);
    }
  }

  /// The wrapper publishes real server sources in JSON; its visible links can
  /// instead be advertisements (not playable servers). Never infer playback
  /// from a label, a `?serv=` link or a missing/empty JSON list.
  static List<ShoofliveServer> parseProviderServers(
    String body, {
    required Uri pageUri,
  }) {
    final script = html_parser.parse(body).querySelector('#sp-data')?.text;
    if (script == null || script.isEmpty || script.length > 200000) {
      return const [];
    }
    try {
      final decoded = jsonDecode(script);
      if (decoded is! Map || decoded['servers'] is! List) return const [];
      final result = <ShoofliveServer>[];
      final seen = <String>{};
      for (final item in decoded['servers'] as List) {
        if (item is! Map) continue;
        final name = item['name'];
        final source = item['src'];
        if (name is! String ||
            source is! String ||
            name.trim().isEmpty ||
            name.trim().startsWith('إعلان')) {
          continue;
        }
        final uri = pageUri.resolve(source.trim());
        if (!_isSafePublicProviderUri(uri) || !seen.add(uri.toString())) {
          continue;
        }
        result.add(ShoofliveServer(name: name.trim(), url: uri.toString()));
      }
      return List.unmodifiable(result);
    } on FormatException {
      return const [];
    }
  }

  /// Reads provider-declared JWPlayer renditions without inventing HLS for
  /// MP4-only servers. Each advertised media URL is validated independently.
  static Map<String, String> parseLabeledSources(
    String body, {
    required Uri pageUri,
  }) {
    if (body.length > 100000) return const {};
    final found = <String, String>{};
    final source = RegExp(
      r'''file\s*:\s*["']([^"']+)["']\s*,\s*label\s*:\s*["']([^"']+)["']''',
      caseSensitive: false,
    );
    for (final match in source.allMatches(body)) {
      if (found.length >= 8) break;
      final label = match.group(2)?.trim() ?? '';
      if (label.isEmpty || label.length > 30) continue;
      final raw = match
          .group(1)!
          .replaceAll(r'\/', '/')
          .replaceAll('&amp;', '&');
      final uri = pageUri.resolve(raw);
      if (_isDirectMediaUri(uri)) {
        found.putIfAbsent(label, () => uri.toString());
      }
    }
    return Map.unmodifiable(found);
  }

  /// Extracts direct HTTPS HLS or MP4 URLs from provider HTML, preserving the
  /// complete query string because signed URLs depend on it.
  static List<ShoofliveServer> parseDirectStreams(
    String body, {
    required Uri pageUri,
  }) {
    final values = <String>{};
    final normalizedBody = body
        .replaceAll(r'\\/', '/')
        .replaceAll('&amp;', '&');
    final patterns = [
      RegExp(
        r'''https?://[^"'\s<>\\]+?\.(?:m3u8|mp4)(?:\?[^"'\s<>\\]*)?''',
        caseSensitive: false,
      ),
      RegExp(
        r'''(?:src|file|source|hls)\s*[:=]\s*["']([^"']+)["']''',
        caseSensitive: false,
      ),
    ];
    for (final pattern in patterns) {
      for (final match in pattern.allMatches(normalizedBody)) {
        final raw = match.groupCount > 0 ? match.group(1) : match.group(0);
        if (raw == null) continue;
        final normalized = raw.replaceAll(r'\\/', '/').replaceAll('&amp;', '&');
        final uri = pageUri.resolve(normalized);
        if (_isDirectMediaUri(uri)) values.add(uri.toString());
      }
    }
    return List.unmodifiable(
      values.map((url) => ShoofliveServer(name: 'المشغل المتاح', url: url)),
    );
  }

  static bool _isDirectMediaUri(Uri uri) =>
      _isSafePublicProviderUri(uri) &&
      RegExp(r'\.(?:m3u8|mp4)$', caseSensitive: false).hasMatch(uri.path);

  static String cleanEpisodeTitle(
    String raw, {
    String? seriesTitle,
    String? urlPath,
  }) {
    // The URL path is the reliable label when live links omit it from text.
    final dubLabel =
        _isDubbed(raw) ||
            _isDubbed(seriesTitle ?? '') ||
            _isDubbed(urlPath ?? '')
        ? 'مدبلجة'
        : 'مترجمة';
    var title = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (seriesTitle != null && seriesTitle.trim().isNotEmpty) {
      title = title.replaceFirst(
        RegExp(RegExp.escape(seriesTitle.trim()), caseSensitive: false),
        '',
      );
    }
    title = title
        .replaceFirst(RegExp(r'^\s*مسلسل\s*'), '')
        .replaceAll(RegExp(r'\s*[-–—:|•]\s*'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final episode = RegExp(
      r'(?:الحلقة|الحلقه)\s*(?:(?:مترجمة|مدبلجة|مدبلج)\s*)?'
      r'(\d+)(?:\s*(?:مترجمة|مدبلجة|مدبلج))?',
    ).firstMatch(title);
    if (episode != null) return 'الحلقة ${episode.group(1)} $dubLabel';
    final number = RegExp(
      r'\b(?:episode|ep)\s*(\d+)\b',
      caseSensitive: false,
    ).firstMatch(title);
    if (number != null) return 'الحلقة ${number.group(1)} $dubLabel';
    return title.isEmpty ? raw.trim() : title;
  }

  /// Returns only the numerically immediate successor. Shooflive catalogue
  /// markup can be newest-first, so using the adjacent DOM row may skip ahead.
  static Episode? nextEpisodeAfter(List<Episode> episodes, int currentEpisode) {
    final expected = currentEpisode + 1;
    for (final episode in episodes) {
      final number =
          episode.episodeNumber ??
          episodeNumberFrom(episode.title) ??
          episodeNumberFrom(episode.watchUrl);
      if (number == expected) return episode;
    }
    return null;
  }

  static int? episodeNumberFrom(String text) {
    final normalized = _decodeTextSafely(
      text,
    ).replaceAll(RegExp(r'[-_]+'), ' ');
    final compact = RegExp(
      r'\bs\d{1,2}\s*e(\d{1,3})\b',
      caseSensitive: false,
    ).firstMatch(normalized);
    if (compact != null) return int.tryParse(compact.group(1)!);
    final match = RegExp(
      r'(?:الحلقة|الحلقه|episode|ep)\s*(?:مترجمة\s*)?(\d+)',
      caseSensitive: false,
    ).firstMatch(normalized);
    return int.tryParse(match?.group(1) ?? '');
  }

  static int? seasonNumberFrom(String text) {
    final normalized = _decodeTextSafely(
      text,
    ).replaceAll(RegExp(r'[-_]+'), ' ');
    final match = RegExp(
      r'(?:الموسم|موسم|season|s)\s*(\d+)',
      caseSensitive: false,
    ).firstMatch(normalized);
    return int.tryParse(match?.group(1) ?? '');
  }

  static Uri _episodePageUri(Uri uri) {
    final segments = uri.pathSegments.where((part) => part.isNotEmpty).toList();
    if (segments.isNotEmpty && segments.last == 'servers') {
      segments.removeLast();
    }
    return uri.replace(
      pathSegments: [...segments, ''],
      query: null,
      fragment: null,
    );
  }

  /// Parses Shooflive's legacy `.slx-slide` and current `article.sl-txt` hero
  /// cards. All navigable and media URLs are restricted to Shooflive HTTPS origins.
  static List<FeaturedContent> parseHomeFeaturedContent(
    String body, {
    required Uri pageUri,
  }) {
    if (!isShoofliveUrl(pageUri)) return const [];
    final document = html_parser.parse(body);
    final seen = <String>{};
    final featured = <FeaturedContent>[];

    // The live ds1 frontend replaced `.slx-slide`/`.slx-watch` with
    // `article.sl-txt`/`.sl-play`; supporting both keeps old mirrors readable.
    for (final slide in document.querySelectorAll(
      '.slx-stage .slx-slide, .sl-show article.sl-txt, article.sl-txt',
    )) {
      final action = slide.querySelector(
        'a.slx-watch[href], a.sl-play[href], '
        'a[href*="/series/"], a[href*="/movies/"]',
      );
      final href = action?.attributes['href']?.trim();
      if (action == null || href == null || href.isEmpty) continue;

      final contentUri = _resolveShoofliveUrl(href, pageUri);
      if (contentUri == null) continue;
      final isSeries = _isContentPermalink(contentUri, 'series');
      final isMovie = _isContentPermalink(contentUri, 'movies');
      if (!isSeries && !isMovie) continue;
      final contentUrl = _withoutQueryAndFragment(contentUri);
      if (!seen.add(contentUrl)) continue;

      // AI-maintenance note: ds1 moved hero artwork beside `.sl-txt`; match the
      // sibling `.sl-pic.sl-w<ID>` using `data-kz-save` instead of treating the
      // small title `<h2><img>` as the full-bleed backdrop.
      dom.Element? showRoot = slide;
      while (showRoot != null && showRoot.attributes['id'] != 'sl-show') {
        showRoot = showRoot.parent;
      }
      final savedId = slide
          .querySelector('[data-kz-save]')
          ?.attributes['data-kz-save']
          ?.trim();
      final matchingPicture =
          savedId != null && RegExp(r'^\d+$').hasMatch(savedId)
          ? showRoot?.querySelector('picture.sl-w$savedId')
          : null;
      final rootPictures =
          showRoot?.querySelectorAll('picture.sl-pic') ?? const <dom.Element>[];
      final uniqueRootPicture = savedId == null && rootPictures.length == 1
          ? rootPictures.single
          : null;
      final picture =
          slide.querySelector('picture.slx-picture, picture') ??
          matchingPicture ??
          uniqueRootPicture;
      final desktopBackdrop = _sourceSetImageUrl(picture, 'min-width', pageUri);
      final mobileBackdrop = _sourceSetImageUrl(picture, 'max-width', pageUri);
      final heroImage =
          picture?.querySelector('img') ??
          slide.querySelector('picture img, img');
      final fallbackBackdrop = _resolveSlideArtworkUrl(
        _elementImageUrl(heroImage),
        pageUri,
      )?.toString();
      final backdropUrl = desktopBackdrop ?? fallbackBackdrop ?? mobileBackdrop;
      if (backdropUrl == null) continue;

      final pathSegments = contentUri.pathSegments
          .where((segment) => segment.isNotEmpty)
          .toList(growable: false);
      if (pathSegments.isEmpty) continue;
      final title = _decodeTextSafely(
        pathSegments.last,
      ).replaceAll(RegExp(r'[-_]+'), ' ').trim();
      if (title.isEmpty) continue;

      final metadata = _firstNonEmpty([
        slide.querySelector('.slx-meta, .sl-meta')?.text,
      ]);
      final liveFacts = slide
          .querySelectorAll('.sl-facts li')
          .map(
            (item) =>
                _firstNonEmpty([item.querySelector('bdi')?.text, item.text]),
          )
          .whereType<String>()
          .toList(growable: false);
      String? year;
      String? country;
      final genres = <String>[];
      for (final value in [
        ...(metadata ?? '').split('•').map((part) => part.trim()),
        ...liveFacts,
      ]) {
        if (value.isEmpty) continue;
        if (year == null && RegExp(r'^\d{4}$').hasMatch(value)) {
          year = value;
        } else if (country == null && _isCountryFact(value)) {
          country = value;
        } else if (!_isShoofliveMetaFact(value)) {
          genres.add(value);
        }
      }

      // The current `sl-txt` slider publishes its wordmark inside `<h2><img>`;
      // inactive slides defer it in `data-src`. Keep the legacy logo selector.
      final logoImage = slide.querySelector('img.slx-work-logo, h2 img');
      final logoUrl = _resolveSlideArtworkUrl(
        _elementImageUrl(logoImage),
        pageUri,
      )?.toString();
      featured.add(
        FeaturedContent(
          title: title,
          description:
              _firstNonEmpty([
                slide.querySelector('.slx-synopsis, .sl-syn')?.text,
              ]) ??
              '',
          backdropUrl: backdropUrl,
          mobileBackdropUrl: mobileBackdrop,
          logoUrl: logoUrl,
          tagline: _firstNonEmpty([
            slide.querySelector('.slx-tagline, .sl-tag')?.text,
          ]),
          year: year,
          genres: List.unmodifiable(genres),
          countries: country == null ? const [] : [country],
          contentUrl: contentUrl,
          watchUrl: contentUrl,
          watchButtonLabel: _firstNonEmpty([
            action.attributes['aria-label'],
            action.text,
          ]),
          contentType: isSeries ? 'tv' : 'movies',
          source: ContentSource.shooflive,
        ),
      );
    }

    return List.unmodifiable(featured);
  }

  /// Reads the URL published by the source without requesting the image. The
  /// live homepage keeps inactive-slide URLs in `data-srcset`; the hero's
  /// `PageView.builder` loads each image only as that page is built.
  static String? _sourceSetImageUrl(
    dom.Element? picture,
    String mediaKeyword,
    Uri pageUri,
  ) {
    if (picture == null) return null;
    for (final source in picture.querySelectorAll(
      'source[srcset], source[data-srcset]',
    )) {
      if (!(source.attributes['media'] ?? '').contains(mediaKeyword)) continue;
      final srcset = _firstNonEmpty([
        source.attributes['srcset'],
        source.attributes['data-srcset'],
      ]);
      if (srcset == null) continue;
      final candidate = srcset
          .split(',')
          .first
          .trim()
          .split(RegExp(r'\s+'))
          .first;
      return _resolveSlideArtworkUrl(candidate, pageUri)?.toString();
    }
    return null;
  }

  /// Redirect workers rotate, but slideshow HTML can keep absolute image URLs
  /// for a previous worker. Rebind only worker-host artwork to the worker that
  /// actually served this document; never rewrite navigation or third-party URLs.
  static Uri? _resolveSlideArtworkUrl(String? raw, Uri pageUri) {
    final image = _resolveShoofliveUrl(raw, pageUri);
    if (image == null) return null;
    if (_shoofWorkerHost.hasMatch(pageUri.host.toLowerCase()) &&
        _shoofWorkerHost.hasMatch(image.host.toLowerCase()) &&
        image.host.toLowerCase() != pageUri.host.toLowerCase()) {
      return image.replace(host: pageUri.host, port: pageUri.port);
    }
    return image;
  }

  static Uri? _resolveShoofliveUrl(String? raw, Uri pageUri) {
    final value = raw?.trim();
    if (value == null || value.isEmpty) return null;
    final uri = pageUri.resolve(value);
    return _isAllowedPageLink(uri, pageUri) ? uri : null;
  }

  /// Parses legacy `.slv2-card` and current `article.sl-sc` search cards.
  /// Rejects navigation/category roots; only actual series permalinks can open
  /// the app's ShoofLive details route.
  static List<Movie> parseSearchPage(String body, {required Uri pageUri}) {
    final document = html_parser.parse(body);
    final seen = <String>{};
    final movies = <Movie>[];

    for (final card in _seriesArchiveCards(document)) {
      final link = _seriesArchiveLink(card);
      final href = link?.attributes['href']?.trim();
      if (link == null) continue;
      if (href == null || href.isEmpty) continue;

      final contentUri = pageUri.resolve(href);
      if (!_isAllowedPageLink(contentUri, pageUri) ||
          !_isContentPermalink(contentUri, 'series')) {
        continue;
      }
      final title = _firstNonEmpty([
        link.attributes['title'],
        link.querySelector('.slv2-name, .sl-tx')?.text,
        card.querySelector('h2, h3, .title, .post-title, .sl-tx')?.text,
        link.text,
        card.text,
      ]);
      if (title == null || _isDubbed(title) || _isDubbed(contentUri.path)) {
        continue;
      }

      final identity = _withoutQueryAndFragment(contentUri);
      if (!seen.add(identity)) continue;
      final image = _cardImageUrl(link) ?? _cardImageUrl(card);
      movies.add(
        Movie(
          title: title,
          imageUrl: _resolvePublicImageUrl(image, pageUri) ?? '',
          contentUrl: identity,
          dataType: 'series',
          source: ContentSource.shooflive,
        ),
      );
    }
    return List.unmodifiable(movies);
  }

  /// Shooflive archives have shipped `.postEp`, `.post`, and `.slv2-card`
  /// cards. Short-series posts can link through `/movies/` despite being
  /// series, so that route is accepted only for the short-series category.
  static Iterable<dom.Element> _seriesArchiveCards(
    dom.Document document,
  ) sync* {
    // AI-maintenance note: the live ds1.shooflive.cfd archive changed its card
    // wrapper to `article.sl-sc`; older-only selectors silently returned [] and
    // made the home row look like a valid empty category instead of a parser
    // mismatch. Keep the poster-link fallback too, so a future wrapper rename
    // does not make every ShoofLive shelf disappear again.
    yield* document.querySelectorAll('.postEp, article.post, article.sl-sc');
    yield* document.querySelectorAll(
      'a.slv2-card[href], .slv2-card a[href], '
      'article a[href*="/series/"], article a[href*="/movies/"]',
    );
    yield* document
        .querySelectorAll('a[href*="/series/"], a[href*="/movies/"]')
        .where((link) => link.querySelector('img') != null);
  }

  static bool _hasRecognizedHomeFeaturedMarkup(String body) {
    final document = html_parser.parse(body);
    return document.querySelector(
          '.slx-stage .slx-slide, #sl-show article.sl-txt, '
          '.sl-show article.sl-txt, article.sl-txt',
        ) !=
        null;
  }

  static bool _hasRecognizedArchiveDocument(String body) {
    final document = html_parser.parse(body);
    return _seriesArchiveCards(document).isNotEmpty ||
        _hasExplicitEmptyState(body, document: document);
  }

  static bool _hasExplicitEmptyState(String body, {dom.Document? document}) {
    final parsed = document ?? html_parser.parse(body);
    if (parsed.querySelector(
          '[data-empty-state], .no-results, .no-result, .empty-state, '
          '.sl-empty, .no-items',
        ) !=
        null) {
      return true;
    }
    final text = parsed.body?.text ?? body;
    return RegExp(
      r'لا توجد مسلسلات|لا توجد نتائج|لم يتم العثور على نتائج|no results|nothing found',
      caseSensitive: false,
    ).hasMatch(text);
  }

  static dom.Element? _seriesArchiveLink(
    dom.Element card, {
    bool includeMoviePermalinks = false,
  }) {
    if (card.localName == 'a' && card.attributes.containsKey('href')) {
      return card;
    }
    return card.querySelector(
      includeMoviePermalinks
          ? 'a[href*="/series/"], a[href*="/movies/"]'
          : 'a[href*="/series/"]',
    );
  }

  /// Parses category archives in both legacy and current Shooflive markup.
  /// The category itself is the authoritative filter: foreign-series URLs are
  /// never requested by this adapter, while dubbed/Arabic entries remain valid
  /// in their corresponding non-foreign archives.
  static List<Movie> parseSeriesCategoryPage(
    String body, {
    required Uri pageUri,
    required ShoofliveSeriesCategory category,
    Uri? identityBaseUri,
  }) {
    final document = html_parser.parse(body);
    final seen = <String>{};
    final movies = <Movie>[];

    for (final article in _seriesArchiveCards(document)) {
      final allowMoviePermalinks = category == ShoofliveSeriesCategory.short;
      final link = _seriesArchiveLink(
        article,
        includeMoviePermalinks: allowMoviePermalinks,
      );
      final href = link?.attributes['href']?.trim();
      if (link == null || href == null || href.isEmpty) continue;

      final contentUri = pageUri.resolve(href);
      final isSeriesPath = _isContentPermalink(contentUri, 'series');
      final isShortSeriesMoviePath =
          allowMoviePermalinks && _isContentPermalink(contentUri, 'movies');
      if (!_isAllowedPageLink(contentUri, pageUri) ||
          (!isSeriesPath && !isShortSeriesMoviePath)) {
        continue;
      }
      final title = _firstNonEmpty([
        link.attributes['title'],
        link.querySelector('.slv2-name')?.text,
        article.querySelector('h2, h3, .title, .post-title')?.text,
        link.text,
      ]);
      if (title == null) continue;
      final isUpcoming = _isUpcoming(
        '${article.querySelector('.sl-bd')?.text ?? ''} ${article.text}',
      );

      final identity = _withoutQueryAndFragment(
        identityBaseUri?.replace(path: contentUri.path) ?? contentUri,
      );
      if (!seen.add(identity)) continue;
      final imageUrl = _cardImageUrl(article);
      movies.add(
        Movie(
          title: title,
          imageUrl: _resolvePublicImageUrl(imageUrl, pageUri) ?? '',
          contentUrl: identity,
          dataType: 'series',
          sourceCategory: category.slug,
          isUpcoming: isUpcoming,
          source: ContentSource.shooflive,
        ),
      );
    }
    return List.unmodifiable(movies);
  }

  static List<Movie> parseTurkishSeriesPage(
    String body, {
    required Uri pageUri,
    Uri? identityBaseUri,
  }) {
    final document = html_parser.parse(body);
    final seen = <String>{};
    final movies = <Movie>[];

    for (final article in _seriesArchiveCards(document)) {
      final link = _seriesArchiveLink(article);
      if (link == null) continue;
      final href = link.attributes['href']?.trim();
      if (href == null || href.isEmpty) continue;

      final title = _firstNonEmpty([
        link.attributes['title'],
        link.querySelector('.slv2-name')?.text,
        article.querySelector('h2, h3, .title, .post-title')?.text,
        link.text,
      ]);
      if (title == null || _isDubbed(title) || _isDubbed(href)) continue;
      final isUpcoming = _isUpcoming(
        '${article.querySelector('.sl-bd')?.text ?? ''} ${article.text}',
      );

      final contentUri = pageUri.resolve(href);
      if (!_isAllowedPageLink(contentUri, pageUri) ||
          !_isContentPermalink(contentUri, 'series')) {
        continue;
      }
      final identity = _withoutQueryAndFragment(
        identityBaseUri?.replace(path: contentUri.path) ?? contentUri,
      );
      if (!seen.add(identity)) continue;

      final imageUrl = _cardImageUrl(article);
      movies.add(
        Movie(
          title: title,
          imageUrl: _resolvePublicImageUrl(imageUrl, pageUri) ?? '',
          contentUrl: identity,
          dataType: 'series',
          sourceCategory: ShoofliveSeriesCategory.turkish.slug,
          isUpcoming: isUpcoming,
          source: ContentSource.shooflive,
        ),
      );
    }
    return List.unmodifiable(movies);
  }

  static ContentDetails? parseSeriesDetails(
    String body, {
    required Uri pageUri,
    Uri? identityBaseUri,
    bool requireTranslatedEpisodes = true,
  }) {
    final document = html_parser.parse(body);
    final info = document.querySelector('.info');
    final title = _firstNonEmpty([
      info?.querySelector('h1')?.text,
      document.querySelector('main h1')?.text,
      document
          .querySelector('meta[property="og:title"]')
          ?.attributes['content'],
    ]);
    if (title == null) return null;

    // AI-maintenance note: the current series template puts release facts in
    // `ul.sv-fx` and story text in `#kz-story`; keep these independent from the
    // legacy `.info .story` layout so DOM changes do not blank the detail page.
    final factItems = <({String label, String value})>[];
    for (final item in document.querySelectorAll('ul.sv-fx li')) {
      final value = _firstNonEmpty([
        item.querySelector('bdi')?.text,
        item.text,
      ]);
      if (value == null) continue;
      factItems.add((
        label: item.attributes['title']?.trim() ?? '',
        value: value,
      ));
    }
    String? factValue(String labelPattern) {
      final pattern = RegExp(labelPattern, caseSensitive: false);
      for (final fact in factItems) {
        if (pattern.hasMatch(fact.label)) return fact.value;
      }
      return null;
    }

    final genres = factItems
        .where(
          (fact) => RegExp(
            r'نوع|تصنيف|genre',
            caseSensitive: false,
          ).hasMatch(fact.label),
        )
        .map((fact) => fact.value)
        .toList(growable: false);
    final country = factValue(r'بلد|country');
    final language = factValue(r'لغة|language');
    final sourceStatus = factValue(r'حالة|status');
    final status =
        _isUpcoming(
          '${document.querySelector('.sl-bd')?.text ?? ''} ${sourceStatus ?? ''}',
        )
        ? 'قريبًا'
        : sourceStatus;
    final description =
        _firstNonEmpty([
          info?.querySelector('.story')?.text,
          document.querySelector('#kz-story p, .kz-st.sv-st p')?.text,
          document.querySelector('#kz-story, .kz-st.sv-st')?.text,
        ]) ??
        '';
    final posterElement = document.querySelector(
      'main .poster img, main img.imgSer, .poster img, img.imgSer, '
      '.sv-poster img, .sv-cover img',
    );
    final posterCandidate =
        _elementImageUrl(posterElement) ??
        document
            .querySelector('meta[property="og:image"]')
            ?.attributes['content'];
    final poster = _resolvePublicImageUrl(posterCandidate, pageUri) ?? '';

    final episodes = <Episode>[];
    final seen = <String>{};
    for (final link in document.querySelectorAll(
      'a[href*="/episode/"], a[href^="episode/"]',
    )) {
      final href = link.attributes['href']?.trim();
      if (href == null || href.isEmpty) continue;
      final episodeUri = pageUri.resolve(href);
      if (!_isAllowedPageLink(episodeUri, pageUri) ||
          !_isContentPermalink(episodeUri, 'episode')) {
        continue;
      }

      final episodeTitle = _firstNonEmpty([
        link.attributes['title'],
        link.querySelector('.title, .post-title')?.text,
        link.text,
      ]);
      final card = _episodeCard(link) ?? link.parent?.parent;
      final announcement = _isEpisodeAnnouncement(episodeTitle, link.text);
      final pathLabel = _decodeTextSafely(episodeUri.path);
      final isTranslated =
          _isTranslated(episodeTitle ?? '') || _isTranslated(pathLabel);
      final isDubbed = _isDubbed(episodeTitle ?? '') || _isDubbed(pathLabel);
      if (episodeTitle == null ||
          (requireTranslatedEpisodes && !isTranslated) ||
          (requireTranslatedEpisodes && isDubbed) ||
          (_isTrailer(card?.text ?? link.text) && !announcement) ||
          _isUnavailable(card?.text ?? link.text)) {
        continue;
      }

      final identityEpisodeUri =
          identityBaseUri?.replace(path: episodeUri.path) ?? episodeUri;
      final identity = _withoutQueryAndFragment(_serverUri(identityEpisodeUri));
      if (!seen.add(identity)) continue;
      final imageCandidate = _cardImageUrl(card ?? link);
      episodes.add(
        Episode(
          title: announcement
              ? 'إعلان ${cleanEpisodeTitle(episodeTitle, seriesTitle: title, urlPath: pathLabel)}'
              : cleanEpisodeTitle(
                  episodeTitle,
                  seriesTitle: title,
                  urlPath: pathLabel,
                ),
          watchUrl: identity,
          seasonNumber: seasonNumberFrom('$episodeTitle ${episodeUri.path}'),
          episodeNumber: episodeNumberFrom('$episodeTitle ${episodeUri.path}'),
          imageUrl: _resolvePublicImageUrl(imageCandidate, pageUri) ?? poster,
          source: ContentSource.shooflive,
        ),
      );
    }

    // ShoofLive renders cast cards in #sv-cr/.sv-cr, which differs from the
    // Fasel Plus .info-cast/.cast-slider markup. Read one portrait per anchor
    // (the hover layer can repeat the image) and map name/role into the shared
    // CastMember model consumed by the details tab.
    final cast = <CastMember>[];
    final seenCast = <String>{};
    for (final card in document.querySelectorAll('#sv-cr > a, .sv-cr > a')) {
      final realName = _firstNonEmpty([
        card.querySelector('b')?.text,
        card.attributes['title'],
      ]);
      if (realName == null) continue;

      final characterName = card.querySelector('small')?.text.trim() ?? '';
      final imageCandidate = _cardImageUrl(card);
      final imageUrl = _resolvePublicImageUrl(imageCandidate, pageUri) ?? '';
      final identity =
          '${realName.toLowerCase()}|${characterName.toLowerCase()}';
      if (!seenCast.add(identity)) continue;

      cast.add(
        CastMember(
          realName: realName,
          characterName: characterName,
          imageUrl: imageUrl,
          // ShoofLive's /actor/<slug>/ pages are not the numeric
          // /person/<id> routes handled by PersonPage, so avoid exposing a
          // tap target that cannot load a filmography.
        ),
      );
    }

    return ContentDetails(
      title: title,
      description: description,
      imageUrl: poster,
      rating: '',
      year: factValue(r'سنة|year') ?? 'N/A',
      backdropUrl: poster,
      isSeries: true,
      episodes: List.unmodifiable(episodes),
      genres: List.unmodifiable(genres),
      countries: country == null ? const [] : [country],
      languages: language == null ? const [] : [language],
      status: status,
      seasonCount: factValue(r'مواسم|seasons?'),
      episodeCount: factValue(r'حلقات|episodes?'),
      cast: List.unmodifiable(cast),
      source: ContentSource.shooflive,
    );
  }

  static Uri _serverUri(Uri episodeUri) {
    final cleanUri = Uri.parse(_withoutQueryAndFragment(episodeUri));
    final segments = cleanUri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList(growable: true);
    if (segments.isNotEmpty && segments.last == 'servers') return cleanUri;
    segments
      ..add('servers')
      ..add('');
    return cleanUri.replace(pathSegments: segments);
  }

  static String _withoutQueryAndFragment(Uri uri) {
    final value = uri.toString();
    final fragment = value.indexOf('#');
    final withoutFragment = fragment < 0 ? value : value.substring(0, fragment);
    final query = withoutFragment.indexOf('?');
    return query < 0 ? withoutFragment : withoutFragment.substring(0, query);
  }

  static final RegExp _shoofWorkerHost = RegExp(
    r'^[a-z0-9-]+\.shooflive\.(?:cfd|buzz)$',
  );

  static bool _isTlsHandshakeFailure(DioException error) {
    // Keep this service web-compatible instead of importing dart:io just to
    // inspect a native transport's exception. Never log the exception text.
    final causeType = error.error?.runtimeType.toString().toLowerCase();
    return causeType != null &&
        (causeType.contains('handshake') || causeType.contains('tls'));
  }

  static bool _isVerificationPage(String body) {
    final head = body.substring(0, body.length < 4096 ? body.length : 4096);
    return RegExp(
      r'just a moment|checking your browser|verify you are human|attention required',
      caseSensitive: false,
    ).hasMatch(head);
  }

  static bool _isSafeHttpsDestination(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      (!uri.hasPort || uri.port == 443);

  static bool _isSafePublicProviderUri(Uri uri) {
    if (!_isSafeHttpsDestination(uri)) return false;
    final host = uri.host.toLowerCase();
    if (host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local') ||
        host.endsWith('.internal') ||
        host.contains(':')) {
      return false;
    }
    if (RegExp(r'^(?:0x[0-9a-f]+|\d+)$').hasMatch(host)) return false;
    final octets = host.split('.');
    final numericHost = RegExp(r'^[0-9.]+$').hasMatch(host);
    if (numericHost && octets.length != 4) return false;
    if (octets.length == 4 &&
        octets.every((part) => int.tryParse(part) != null)) {
      final ip = octets.map(int.parse).toList(growable: false);
      if (ip.any((part) => part < 0 || part > 255)) return false;
      final privateAddress =
          ip[0] == 0 ||
          ip[0] == 10 ||
          ip[0] == 127 ||
          (ip[0] == 100 && ip[1] >= 64 && ip[1] <= 127) ||
          (ip[0] == 169 && ip[1] == 254) ||
          (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31) ||
          (ip[0] == 192 && ip[1] == 0 && ip[2] == 0) ||
          (ip[0] == 192 && ip[1] == 0 && ip[2] == 2) ||
          (ip[0] == 192 && ip[1] == 88 && ip[2] == 99) ||
          (ip[0] == 192 && ip[1] == 168) ||
          (ip[0] == 198 && (ip[1] == 18 || ip[1] == 19)) ||
          (ip[0] == 198 && ip[1] == 51 && ip[2] == 100) ||
          (ip[0] == 203 && ip[1] == 0 && ip[2] == 113) ||
          ip[0] >= 224;
      if (privateAddress) return false;
    }
    return true;
  }

  static bool _isAllowedPageLink(Uri candidate, Uri pageUri) =>
      _isSafeHttpsDestination(candidate) &&
      (candidate.host.toLowerCase() == pageUri.host.toLowerCase() ||
          isShoofliveUrl(candidate));

  static Uri _canonicalizeShoofliveRedirect(Uri destination) {
    // The site's redirect center emits https://worker//archive/. Keep the
    // approved host, path contents, and query exactly as supplied, correcting
    // only duplicate leading path slashes before a network/browser request.
    // A genuine Location: / is never replaced with the requested archive.
    if (!isShoofliveUrl(destination)) return destination;
    final absolute = destination.toString();
    final origin = destination.origin;
    final suffix = absolute.substring(origin.length);
    if (!suffix.startsWith('//')) return destination;
    final route = suffix.replaceFirst(RegExp(r'^/+'), '');
    return Uri.parse('$origin/$route');
  }

  static String _normalizedRoutePath(String path) {
    final segments = path
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList(growable: false);
    return segments.isEmpty ? '/' : '/${segments.join('/')}/';
  }

  static bool _isContentPermalink(Uri uri, String section) {
    final segments = uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList(growable: false);
    if (section == 'episode') {
      return segments.length >= 2 &&
          segments.contains(section) &&
          segments.last != 'servers';
    }
    return segments.length >= 2 && segments.first == section;
  }

  static bool isShoofliveUrl(Uri uri) {
    if (!_isSafeHttpsDestination(uri)) return false;
    final host = uri.host.toLowerCase();
    // shooflive.vip is a site redirect alias seen handing off to its allowlisted
    // worker. Keep this exact-host only; never widen the suffix allowlist.
    return host == 'shooflive.watch' ||
        host == 'shooflive.vip' ||
        host == 's1.shooflive.cyou' ||
        _shoofWorkerHost.hasMatch(host);
  }

  static bool _isCountryFact(String value) => RegExp(
    r'^(?:تركيا|تركي|تركية|عربي|عربية|مصر|مصري|مصرية|سوريا|سوري|سورية|'
    r'كوري|كورية|كوريا الجنوبية|آسيوي|آسيوية|ياباني|يابانية|صيني|صينية|'
    r'هندي|هندية|أمريكي|أمريكية|بريطاني|بريطانية|لبناني|لبنانية)$',
  ).hasMatch(value.trim());

  static bool _isShoofliveMetaFact(String value) => RegExp(
    r'^(?:مستمر|مكتمل|منتهي|متوقف|موسم\s+.+|\d+\s+حلقات?|'
    r'مترجم|مترجمة|مدبلج|مدبلجة)$',
  ).hasMatch(value.trim());

  static bool _isTranslated(String text) =>
      text.contains('مترجم') || text.contains('مترجمة');

  static bool _isDubbed(String text) =>
      text.contains('مدبلج') || text.contains('مدبلجة');

  // The live category includes announced shows without episodes, and series
  // pages may advertise a future episode in place of a playable one.
  static bool _isUpcoming(String text) => text
      .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u06D6-\u06ED]'), '')
      .contains('قريبا');

  // Only an explicitly announced episode link is retained as a non-playable
  // badge card; generic promotional text elsewhere on the article is not.
  static bool _isEpisodeAnnouncement(String? title, String linkText) =>
      RegExp(
        r'^(?:إعلان|اعلان)\s+(?:حلقة|الحلقة)',
      ).hasMatch((title ?? '').trim()) ||
      RegExp(r'^(?:إعلان|اعلان)\s+(?:حلقة|الحلقة)').hasMatch(linkText.trim());

  static bool _isTrailer(String text) =>
      text.contains('إعلان حلقة') ||
      text.contains('اعلان حلقة') ||
      text.contains('برومو');

  static bool _isUnavailable(String text) =>
      text.contains('سيتم اضافة الحلقة') ||
      text.contains('سيتم إضافة الحلقة') ||
      text.contains('فور نزولها');

  static dom.Element? _episodeCard(dom.Element element) {
    var ancestor = element.parent;
    while (ancestor != null) {
      if (ancestor.localName == 'article' ||
          ancestor.classes.contains('postEp')) {
        return ancestor;
      }
      ancestor = ancestor.parent;
    }
    return null;
  }

  /// Reads deferred and responsive image sources before the placeholder `src`.
  static String? _imageUrl(Map<Object, String>? attributes) {
    if (attributes == null) return null;
    for (final key in const [
      'data-src',
      'data-lazy-src',
      'data-original',
      'data-original-src',
      'data-url',
      'data-image',
      'data-full',
      'data-bg',
      'data-background',
      'data-background-image',
      'data-lazy-srcset',
      'data-srcset',
      'srcset',
      'src',
    ]) {
      final raw = attributes[key]?.trim();
      final value = key.endsWith('srcset') ? _bestSrcSetImage(raw) : raw;
      if (_isUsableImageSource(value)) return value;
    }
    return null;
  }

  static String? _bestSrcSetImage(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    String? bestSource;
    var bestScore = -1.0;
    for (final candidate in raw.split(',')) {
      final parts = candidate.trim().split(RegExp(r'\s+'));
      if (parts.isEmpty || !_isUsableImageSource(parts.first)) continue;
      var score = 0.0;
      if (parts.length > 1) {
        final descriptor = parts[1].toLowerCase();
        if (descriptor.endsWith('w')) {
          score =
              double.tryParse(descriptor.substring(0, descriptor.length - 1)) ??
              0;
        } else if (descriptor.endsWith('x')) {
          score =
              (double.tryParse(
                    descriptor.substring(0, descriptor.length - 1),
                  ) ??
                  0) *
              10000;
        }
      }
      if (score > bestScore) {
        bestScore = score;
        bestSource = parts.first;
      }
    }
    return bestSource;
  }

  static bool _isUsableImageSource(String? value) {
    if (value == null || value.trim().isEmpty) return false;
    final candidate = value.trim();
    return !candidate.startsWith('data:') &&
        !candidate.startsWith('javascript:') &&
        !candidate.toLowerCase().contains('blank.gif');
  }

  static String? _elementImageUrl(dom.Element? element) {
    if (element == null) return null;
    final picture = element.localName == 'picture'
        ? element
        : element.parent?.localName == 'picture'
        ? element.parent
        : null;
    if (picture != null) {
      for (final source in picture.querySelectorAll('source')) {
        final sourceUrl = _imageUrl(source.attributes);
        if (sourceUrl != null) return sourceUrl;
      }
    }
    return _imageUrl(element.attributes) ??
        _backgroundImageUrl(element.attributes['style']);
  }

  static String? _cardImageUrl(dom.Element card) {
    final picture = card.localName == 'picture'
        ? card
        : card.querySelector('picture');
    if (picture != null) {
      final pictureUrl = _elementImageUrl(picture);
      if (pictureUrl != null) return pictureUrl;
    }

    final image = card.localName == 'img'
        ? card
        : card.querySelector('.poster img, img.imgSer, img');
    final imageUrl = _elementImageUrl(image);
    if (imageUrl != null) return imageUrl;

    final directUrl =
        _imageUrl(card.attributes) ??
        _backgroundImageUrl(card.attributes['style']);
    if (directUrl != null) return directUrl;
    for (final styled in card.querySelectorAll('[style]')) {
      final background = _backgroundImageUrl(styled.attributes['style']);
      if (background != null) return background;
    }
    return null;
  }

  static String? _backgroundImageUrl(String? style) {
    if (style == null || style.isEmpty) return null;
    final match = RegExp(
      r'''url\(\s*["']?([^"')\s]+)["']?\s*\)''',
      caseSensitive: false,
    ).firstMatch(style);
    final value = match?.group(1)?.trim();
    return _isUsableImageSource(value) ? value : null;
  }

  static String? _resolvePublicImageUrl(String? raw, Uri pageUri) {
    final value = raw?.trim();
    if (value == null || value.isEmpty) return null;
    try {
      final resolved = pageUri.resolve(value);
      return _isSafePublicProviderUri(resolved) ? resolved.toString() : null;
    } on FormatException {
      return null;
    }
  }

  static String _decodeTextSafely(String text) {
    try {
      return Uri.decodeFull(text);
    } catch (_) {
      return text;
    }
  }

  static String? _firstNonEmpty(Iterable<String?> candidates) {
    for (final candidate in candidates) {
      final value = candidate?.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }
}
