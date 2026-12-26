import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'package:dio/dio.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/utils/api_cache.dart';
import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/services/hidden_webview/hidden_webview_bridge.dart';
import 'package:fasel_plus/services/mirror_quality_extractor.dart';
import 'package:fasel_plus/services/shooflive_packed_stream_extractor.dart';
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
       _browserLoader = browserLoader ?? _loadBrowserHtml;

  // Canonical site origin. Its public pages redirect to rotating Shooflive
  // worker subdomains; the old s1 host resets native TLS connections.
  static const String canonicalBaseUrl = 'https://shooflive.watch';
  static const String _resolvedOriginKey = 'shooflive_resolved_origin';
  static const String _homeFeaturedCacheKey = 'shooflive|home|featured';
  static const Duration _timeout = Duration(seconds: 18);
  static const int _maxRedirectHops = 8;

  String _baseUrl = canonicalBaseUrl;
  Future<void>? _originInitialization;
  String get baseUrl => _baseUrl;

  final Dio _dio;
  final Future<({String body, Uri uri})?> Function(Uri) _browserLoader;

  /// The native HTTP handshake can be reset even when the same public page
  /// opens in a browser. Reuse the app's single headless browser for catalogue
  /// HTML only; never copy browser cookies or disable TLS verification.
  /// Rechecks the public catalogue origin once on every process launch. A
  /// previously verified origin remains usable while the probe runs; only a
  /// successful final document from an approved Shooflive host can replace it.
  Future<void> initializeSourceOrigin() =>
      _originInitialization ??= _refreshSourceOrigin();

  Future<void> _refreshSourceOrigin() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = _validatedOrigin(prefs.getString(_resolvedOriginKey));
      if (cached != null) _baseUrl = cached;

      var current = Uri.parse(canonicalBaseUrl);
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
        current = destination;
      }
    } catch (_) {
      // Keep the last verified/canonical origin; a transient failure must not
      // erase a good destination or block application startup.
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

  static Future<({String body, Uri uri})?> _loadBrowserHtml(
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
        body.isEmpty) {
      return null;
    }
    // Keep the browser's final URL as the document base. Shooflive may change
    // both host and path while redirecting; relative episode/poster links must
    // resolve against the destination page rather than the original request.
    return (body: body, uri: landed);
  }

  Future<({String body, Uri uri})?> _readHtml(
    Uri uri, {
    bool allowBrowserFallback = true,
  }) async {
    await initializeSourceOrigin();
    if (!isShoofliveUrl(uri)) return null;
    // Saved cards can point at the canonical host or a worker from a previous
    // launch. Keep their path, but route them through the freshly verified host.
    final activeOrigin = Uri.parse(baseUrl);
    var current = uri.host == activeOrigin.host
        ? uri
        : uri.replace(host: activeOrigin.host);
    for (var attempt = 0; attempt < _maxRedirectHops; attempt++) {
      try {
        final response = await _dio.get<String>(
          current.toString(),
          options: Options(
            headers: {'Referer': '$baseUrl/turkish-series/'},
            responseType: ResponseType.plain,
            followRedirects: false,
          ),
        );
        if (response.statusCode == 200) {
          final body = response.data;
          if (body == null || body.isEmpty) return null;
          await _adoptResolvedOrigin(current);
          return (body: body, uri: current);
        }
        final location = response.headers.value('location');
        if (response.statusCode != null &&
            response.statusCode! >= 300 &&
            response.statusCode! < 400 &&
            location != null) {
          final redirected = current.resolve(location);
          if (!_isSafePublicProviderUri(redirected) ||
              (!allowBrowserFallback && !isShoofliveUrl(redirected))) {
            throw StateError('Shooflive redirected to an unsafe URL');
          }
          current = redirected;
          continue;
        }
        return null;
      } on DioException catch (error) {
        if (!allowBrowserFallback ||
            (error.type != DioExceptionType.connectionError &&
                error.type != DioExceptionType.unknown)) {
          rethrow;
        }
        final page = await _browserLoader(current);
        if (page == null ||
            page.body.isEmpty ||
            !_isSafePublicProviderUri(page.uri)) {
          rethrow;
        }
        await _adoptResolvedOrigin(page.uri);
        return page;
      }
    }
    throw StateError('Shooflive redirected too many times');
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

  static Dio _createDio() => Dio(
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
      },
      validateStatus: (status) =>
          status != null && status >= 200 && status < 400,
    ),
  );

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
        if (fetched == null) return const [];
        final identityBaseUri = isShoofliveUrl(fetched.uri) ? null : uri;
        if (category == ShoofliveSeriesCategory.turkish) {
          return parseTurkishSeriesPage(
            fetched.body,
            pageUri: fetched.uri,
            identityBaseUri: identityBaseUri,
          );
        }
        return parseSeriesCategoryPage(
          fetched.body,
          pageUri: fetched.uri,
          category: category,
          identityBaseUri: identityBaseUri,
        );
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
    if (fetched == null) return const [];
    return parseSearchPage(fetched.body, pageUri: fetched.uri);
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
    final page = await _readHtml(
      Uri.parse(baseUrl),
      allowBrowserFallback: false,
    );
    if (page == null || !isShoofliveUrl(page.uri)) return const [];
    return parseHomeFeaturedContent(page.body, pageUri: page.uri);
  }

  /// Loads a Shooflive series page. Turkish-subtitled cards retain the
  /// existing translated-only episode rule; other non-foreign categories may
  /// publish Arabic-original or dubbed episode titles instead.
  Future<ContentDetails?> fetchSeriesDetails(
    String url, {
    String? sourceCategory,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !isShoofliveUrl(uri)) return null;
    final page = await _readHtml(uri);
    if (page == null) return null;
    return parseSeriesDetails(
      page.body,
      pageUri: page.uri,
      identityBaseUri: isShoofliveUrl(page.uri) ? null : uri,
      requireTranslatedEpisodes:
          sourceCategory == null ||
          sourceCategory == ShoofliveSeriesCategory.turkish.slug,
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
  }) async {
    final input = Uri.tryParse(url);
    if (input == null || !isShoofliveUrl(input)) return const [];
    final episodeUri = _episodePageUri(input);
    var page = await _readHtml(episodeUri);
    if (page == null) return const [];
    var players = parsePlaybackServers(page.body, pageUri: page.uri);
    if (players.isEmpty) {
      page = await _readHtml(_serverUri(episodeUri));
      if (page == null) return const [];
      players = parsePlaybackServers(page.body, pageUri: page.uri);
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
    return result;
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
    try {
      final page = await _readProviderHtml(uri, referer: referer);
      if (page == null) return (streams: streams, children: children);
      final body = page.body;
      final published = page.uri.host == 'shooof.online'
          ? parseProviderServers(body, pageUri: page.uri)
          : parsePlaybackServers(body, pageUri: page.uri);
      children.addAll(
        published.map((server) => (server: server, referer: page.uri)),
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
              headers: {'Referer': page.uri.toString()},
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
      candidates.addAll(parseLabeledSources(body, pageUri: page.uri));
      if (candidates.isNotEmpty) {
        final auto = candidates.remove('auto');
        final localizedAuto = candidates.remove('تلقائي');
        final main = auto ?? localizedAuto ?? candidates.values.first;
        candidates.removeWhere((_, value) => value == main);
        streams.add(
          ShoofliveServer(
            name: player.name,
            url: main,
            headers: {'Referer': page.uri.toString()},
            qualities: Map.unmodifiable(candidates),
          ),
        );
      } else {
        streams.addAll(
          parseDirectStreams(body, pageUri: page.uri).map(
            (source) => ShoofliveServer(
              name: player.name,
              url: source.url,
              headers: {'Referer': page.uri.toString()},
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
    if (url == null || !url.path.toLowerCase().endsWith('.m3u8')) {
      return server;
    }
    try {
      final response = await _dio.get<String>(
        server.url,
        options: Options(
          responseType: ResponseType.plain,
          headers: server.headers,
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      final manifest = response.data;
      if (response.statusCode != 200 ||
          manifest == null ||
          manifest.length > 100000 ||
          !manifest.trimLeft().startsWith('#EXTM3U')) {
        return server;
      }
      return ShoofliveServer(
        name: server.name,
        url: server.url,
        headers: server.headers,
        qualities: Map.unmodifiable({
          ...server.qualities,
          ...parseHlsVariants(manifest, masterUri: url),
        }),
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

  static String cleanEpisodeTitle(String raw, {String? seriesTitle}) {
    // The series marker resolves contradictory episode-page labels.
    final dubLabel = _isDubbed(raw) || _isDubbed(seriesTitle ?? '')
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

  /// Parses the Shooflive homepage's published `.slx-slide` cards.
  /// All navigable and media URLs are restricted to Shooflive HTTPS origins.
  static List<FeaturedContent> parseHomeFeaturedContent(
    String body, {
    required Uri pageUri,
  }) {
    if (!isShoofliveUrl(pageUri)) return const [];
    final document = html_parser.parse(body);
    final seen = <String>{};
    final featured = <FeaturedContent>[];

    for (final slide in document.querySelectorAll('.slx-stage .slx-slide')) {
      final action = slide.querySelector('a.slx-watch[href]');
      final href = action?.attributes['href']?.trim();
      if (action == null || href == null || href.isEmpty) continue;

      final contentUri = _resolveShoofliveUrl(href, pageUri);
      if (contentUri == null) continue;
      final isSeries = contentUri.path.contains('/series/');
      final isMovie = contentUri.path.contains('/movies/');
      if (!isSeries && !isMovie) continue;
      final contentUrl = _withoutQueryAndFragment(contentUri);
      if (!seen.add(contentUrl)) continue;

      final picture = slide.querySelector('picture.slx-picture');
      final desktopBackdrop = _sourceSetImageUrl(picture, 'min-width', pageUri);
      final mobileBackdrop = _sourceSetImageUrl(picture, 'max-width', pageUri);
      final fallbackBackdrop = _resolveShoofliveUrl(
        picture?.querySelector('img')?.attributes['src'],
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

      final metadata = _firstNonEmpty([slide.querySelector('.slx-meta')?.text]);
      String? year;
      final genres = <String>[];
      for (final part in (metadata ?? '').split('•')) {
        final value = part.trim();
        if (value.isEmpty) continue;
        if (year == null && RegExp(r'^\d{4}$').hasMatch(value)) {
          year = value;
        } else {
          genres.add(value);
        }
      }

      final logoUrl = _resolveShoofliveUrl(
        slide.querySelector('img.slx-work-logo')?.attributes['src'],
        pageUri,
      )?.toString();
      featured.add(
        FeaturedContent(
          title: title,
          description:
              _firstNonEmpty([slide.querySelector('.slx-synopsis')?.text]) ??
              '',
          backdropUrl: backdropUrl,
          mobileBackdropUrl: mobileBackdrop,
          logoUrl: logoUrl,
          tagline: _firstNonEmpty([slide.querySelector('.slx-tagline')?.text]),
          year: year,
          genres: List.unmodifiable(genres),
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

  static String? _sourceSetImageUrl(
    dom.Element? picture,
    String mediaKeyword,
    Uri pageUri,
  ) {
    if (picture == null) return null;
    for (final source in picture.querySelectorAll('source[srcset]')) {
      if (!(source.attributes['media'] ?? '').contains(mediaKeyword)) continue;
      final srcset = source.attributes['srcset']?.trim();
      if (srcset == null || srcset.isEmpty) continue;
      final candidate = srcset
          .split(',')
          .first
          .trim()
          .split(RegExp(r'\s+'))
          .first;
      return _resolveShoofliveUrl(candidate, pageUri)?.toString();
    }
    return null;
  }

  static Uri? _resolveShoofliveUrl(String? raw, Uri pageUri) {
    final value = raw?.trim();
    if (value == null || value.isEmpty) return null;
    final uri = pageUri.resolve(value);
    return _isAllowedPageLink(uri, pageUri) ? uri : null;
  }

  /// Parses the live Shooflive search cards (`.slv2-grid .slv2-card`).
  /// Search results currently expose series links; reject other content paths
  /// because the app's Shooflive detail route is series/episode based.
  static List<Movie> parseSearchPage(String body, {required Uri pageUri}) {
    final document = html_parser.parse(body);
    final seen = <String>{};
    final movies = <Movie>[];

    for (final link in document.querySelectorAll(
      '.slv2-grid a.slv2-card[href]',
    )) {
      final href = link.attributes['href']?.trim();
      if (href == null || href.isEmpty) continue;

      final contentUri = pageUri.resolve(href);
      if (!_isAllowedPageLink(contentUri, pageUri) ||
          !contentUri.path.contains('/series/')) {
        continue;
      }
      final title = _firstNonEmpty([
        link.attributes['title'],
        link.querySelector('.slv2-name')?.text,
        link.text,
      ]);
      if (title == null || _isDubbed(title) || _isDubbed(contentUri.path)) {
        continue;
      }

      final identity = _withoutQueryAndFragment(contentUri);
      if (!seen.add(identity)) continue;
      final image = _imageUrl(link.querySelector('img')?.attributes);
      movies.add(
        Movie(
          title: title,
          imageUrl: image == null ? '' : pageUri.resolve(image).toString(),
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
    yield* document.querySelectorAll('.postEp, article.post');
    yield* document.querySelectorAll('a.slv2-card[href], .slv2-card a[href]');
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
      final isSeriesPath = contentUri.path.contains('/series/');
      final isShortSeriesMoviePath =
          allowMoviePermalinks && contentUri.path.contains('/movies/');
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

      final identity = _withoutQueryAndFragment(
        identityBaseUri?.replace(path: contentUri.path) ?? contentUri,
      );
      if (!seen.add(identity)) continue;
      final image = article.querySelector('.poster img, img.imgSer, img');
      final imageUrl = _imageUrl(image?.attributes);
      movies.add(
        Movie(
          title: title,
          imageUrl: imageUrl == null
              ? ''
              : pageUri.resolve(imageUrl).toString(),
          contentUrl: identity,
          dataType: 'series',
          sourceCategory: category.slug,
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
      if (title == null ||
          _isDubbed(title) ||
          _isDubbed(href) ||
          _isUpcoming(article.text)) {
        continue;
      }

      final contentUri = pageUri.resolve(href);
      if (!_isAllowedPageLink(contentUri, pageUri) ||
          !contentUri.path.contains('/series/')) {
        continue;
      }
      final identity = _withoutQueryAndFragment(
        identityBaseUri?.replace(path: contentUri.path) ?? contentUri,
      );
      if (!seen.add(identity)) continue;

      final image = article.querySelector('.poster img, img.imgSer, img');
      final imageUrl = _imageUrl(image?.attributes);
      movies.add(
        Movie(
          title: title,
          imageUrl: imageUrl == null
              ? ''
              : pageUri.resolve(imageUrl).toString(),
          contentUrl: identity,
          dataType: 'series',
          sourceCategory: ShoofliveSeriesCategory.turkish.slug,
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

    final description = info?.querySelector('.story')?.text.trim() ?? '';
    final posterElement = document.querySelector(
      'main .poster img, main img.imgSer, .poster img, img.imgSer',
    );
    final posterCandidate =
        _imageUrl(posterElement?.attributes) ??
        document
            .querySelector('meta[property="og:image"]')
            ?.attributes['content'];
    final poster = posterCandidate == null
        ? ''
        : pageUri.resolve(posterCandidate).toString();

    final episodes = <Episode>[];
    final seen = <String>{};
    for (final link in document.querySelectorAll(
      'a[href*="/episode/"], a[href^="episode/"]',
    )) {
      final href = link.attributes['href']?.trim();
      if (href == null || href.isEmpty) continue;
      final episodeUri = pageUri.resolve(href);
      if (!_isAllowedPageLink(episodeUri, pageUri) ||
          !episodeUri.path.contains('/episode/')) {
        continue;
      }

      final episodeTitle = _firstNonEmpty([
        link.attributes['title'],
        link.querySelector('.title, .post-title')?.text,
        link.text,
      ]);
      final card = _episodeCard(link) ?? link.parent?.parent;
      final announcement = _isEpisodeAnnouncement(episodeTitle, link.text);
      if (episodeTitle == null ||
          (requireTranslatedEpisodes && !_isTranslated(episodeTitle)) ||
          (requireTranslatedEpisodes && _isDubbed(episodeTitle)) ||
          (_isTrailer(card?.text ?? link.text) && !announcement) ||
          _isUnavailable(card?.text ?? link.text)) {
        continue;
      }

      final identityEpisodeUri =
          identityBaseUri?.replace(path: episodeUri.path) ?? episodeUri;
      final identity = _withoutQueryAndFragment(_serverUri(identityEpisodeUri));
      if (!seen.add(identity)) continue;
      final image = card?.querySelector('img');
      final imageCandidate = _imageUrl(image?.attributes);
      episodes.add(
        Episode(
          title: announcement
              ? 'إعلان ${cleanEpisodeTitle(episodeTitle, seriesTitle: title)}'
              : cleanEpisodeTitle(episodeTitle, seriesTitle: title),
          watchUrl: identity,
          seasonNumber: seasonNumberFrom('$episodeTitle ${episodeUri.path}'),
          episodeNumber: episodeNumberFrom('$episodeTitle ${episodeUri.path}'),
          imageUrl: imageCandidate == null
              ? poster
              : pageUri.resolve(imageCandidate).toString(),
          source: ContentSource.shooflive,
        ),
      );
    }

    return ContentDetails(
      title: title,
      description: description,
      imageUrl: poster,
      rating: '',
      year: '',
      backdropUrl: poster,
      isSeries: true,
      episodes: List.unmodifiable(episodes),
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
    final octets = host.split('.');
    if (octets.length == 4 &&
        octets.every((part) => int.tryParse(part) != null)) {
      final ip = octets.map(int.parse).toList(growable: false);
      if (ip.any((part) => part < 0 || part > 255)) return false;
      final privateAddress =
          ip[0] == 0 ||
          ip[0] == 10 ||
          ip[0] == 127 ||
          (ip[0] == 169 && ip[1] == 254) ||
          (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31) ||
          (ip[0] == 192 && ip[1] == 168);
      if (privateAddress) return false;
    }
    return true;
  }

  static bool _isAllowedPageLink(Uri candidate, Uri pageUri) =>
      _isSafeHttpsDestination(candidate) &&
      (candidate.host.toLowerCase() == pageUri.host.toLowerCase() ||
          isShoofliveUrl(candidate));

  static bool isShoofliveUrl(Uri uri) {
    if (!_isSafeHttpsDestination(uri)) return false;
    final host = uri.host.toLowerCase();
    return host == 'shooflive.watch' ||
        host == 's1.shooflive.cyou' ||
        _shoofWorkerHost.hasMatch(host);
  }

  static bool _isTranslated(String text) =>
      text.contains('مترجم') || text.contains('مترجمة');

  static bool _isDubbed(String text) =>
      text.contains('مدبلج') || text.contains('مدبلجة');

  // The live category includes announced shows without episodes, and series
  // pages may advertise a future episode in place of a playable one.
  static bool _isUpcoming(String text) =>
      text.contains('قريباً') || text.contains('قريبا');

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

  static String? _imageUrl(Map<Object, String>? attributes) {
    if (attributes == null) return null;
    for (final key in const [
      'data-src',
      'data-lazy-src',
      'data-original',
      'src',
    ]) {
      final value = attributes[key]?.trim();
      if (value != null && value.isNotEmpty && !value.startsWith('data:')) {
        return value;
      }
    }
    return null;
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
