import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'package:dio/dio.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/services/hidden_webview/hidden_webview_bridge.dart';
import 'package:fasel_plus/services/mirror_quality_extractor.dart';
import 'package:fasel_plus/services/shooflive_packed_stream_extractor.dart';

/// One direct media stream resolved from an episode's published player.
class ShoofliveServer {
  const ShoofliveServer({
    required this.name,
    required this.url,
    this.headers = const {},
  });

  final String name;
  final String url;
  final Map<String, String> headers;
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
  static const String baseUrl = 'https://shooflive.watch';
  static const Duration _timeout = Duration(seconds: 18);
  static const int _maxRedirectHops = 8;

  final Dio _dio;
  final Future<({String body, Uri uri})?> Function(Uri) _browserLoader;

  /// The native HTTP handshake can be reset even when the same public page
  /// opens in a browser. Reuse the app's single headless browser for catalogue
  /// HTML only; never copy browser cookies or disable TLS verification.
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

  Future<({String body, Uri uri})?> _readHtml(Uri uri) async {
    if (!isShoofliveUrl(uri)) return null;
    // Old saved cards still point at s1; request the same path through the
    // verified canonical origin instead of retrying its broken TLS endpoint.
    var current = uri.host == 's1.shooflive.cyou'
        ? uri.replace(host: Uri.parse(baseUrl).host)
        : uri;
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
          return body == null || body.isEmpty
              ? null
              : (body: body, uri: current);
        }
        final location = response.headers.value('location');
        if (response.statusCode != null &&
            response.statusCode! >= 300 &&
            response.statusCode! < 400 &&
            location != null) {
          final redirected = current.resolve(location);
          if (!_isSafePublicProviderUri(redirected)) {
            throw StateError('Shooflive redirected to an unsafe URL');
          }
          current = redirected;
          continue;
        }
        return null;
      } on DioException catch (error) {
        if (error.type != DioExceptionType.connectionError &&
            error.type != DioExceptionType.unknown) {
          rethrow;
        }
        final page = await _browserLoader(current);
        if (page == null ||
            page.body.isEmpty ||
            !_isSafePublicProviderUri(page.uri)) {
          rethrow;
        }
        return page;
      }
    }
    throw StateError('Shooflive redirected too many times');
  }

  static Dio _createDio() => Dio(
    BaseOptions(
      baseUrl: baseUrl,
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

  /// Returns one server-rendered page from the Turkish-series category.
  /// Page 1 is `/turkish-series/`; later pages use `/page/{n}/`.
  Future<List<Movie>> fetchTurkishSeries({int page = 1}) async {
    if (page < 1) return const [];
    final path = page == 1 ? '/turkish-series/' : '/turkish-series/page/$page/';
    final uri = Uri.parse('$baseUrl$path');
    final fetched = await _readHtml(uri);
    if (fetched == null) return const [];
    return parseTurkishSeriesPage(
      fetched.body,
      pageUri: fetched.uri,
      identityBaseUri: isShoofliveUrl(fetched.uri) ? null : uri,
    );
  }

  /// Loads a Shooflive series page and keeps only explicitly translated episodes.
  Future<ContentDetails?> fetchSeriesDetails(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !isShoofliveUrl(uri)) return null;
    final page = await _readHtml(uri);
    if (page == null) return null;
    return parseSeriesDetails(
      page.body,
      pageUri: page.uri,
      identityBaseUri: isShoofliveUrl(page.uri) ? null : uri,
    );
  }

  /// Resolves the episode iframe and bounded HTTPS provider chain to direct
  /// media. Provider destinations must be public HTTPS hosts.
  Future<List<ShoofliveServer>> fetchPlaybackServers(String url) async {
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
    final pending = Queue<({ShoofliveServer server, Uri referer})>();
    pending.addAll(players.map((server) => (server: server, referer: pageUri)));
    final visited = <String>{};
    while (pending.isNotEmpty && visited.length < 12) {
      final item = pending.removeFirst();
      final player = item.server;
      final playerUri = Uri.parse(player.url);
      if (_isDirectMediaUri(playerUri)) {
        streams.add(
          ShoofliveServer(
            name: player.name,
            url: player.url,
            headers: {'Referer': item.referer.toString()},
          ),
        );
        continue;
      }
      if (!_isSafePublicProviderUri(playerUri)) continue;
      if (!visited.add(playerUri.toString())) continue;
      try {
        final providerPage = await _readProviderHtml(
          playerUri,
          referer: item.referer,
        );
        if (providerPage == null) continue;
        final body = providerPage.body;
        final published = providerPage.uri.host == 'shooof.online'
            ? parseProviderServers(body, pageUri: providerPage.uri)
            : parsePlaybackServers(body, pageUri: providerPage.uri);
        pending.addAll(
          published.map(
            (server) => (server: server, referer: providerPage.uri),
          ),
        );
        final packedStreams = await _parsePackedStreams(body);
        for (final url in packedStreams) {
          final streamUri = Uri.tryParse(url);
          if (streamUri == null || !_isDirectMediaUri(streamUri)) continue;
          streams.add(
            ShoofliveServer(
              name: player.name,
              url: streamUri.toString(),
              headers: {'Referer': providerPage.uri.toString()},
            ),
          );
        }
        if (packedStreams.isNotEmpty) continue;
        final qualities = MirrorQualityExtractor.parse(body);
        for (final entry in qualities.entries) {
          final streamUri = Uri.tryParse(entry.value);
          if (streamUri == null || !_isDirectMediaUri(streamUri)) continue;
          streams.add(
            ShoofliveServer(
              name: '${player.name} - ${entry.key}',
              url: streamUri.toString(),
              headers: {'Referer': providerPage.uri.toString()},
            ),
          );
        }
        if (qualities.isEmpty) {
          final direct = parseDirectStreams(body, pageUri: providerPage.uri);
          streams.addAll(
            direct.map(
              (stream) => ShoofliveServer(
                name: player.name,
                url: stream.url,
                headers: {'Referer': providerPage.uri.toString()},
              ),
            ),
          );
        }
      } on DioException {
        // A provider may be temporarily unavailable; other published players
        // remain eligible and no insecure fallback is attempted.
      }
    }
    final seen = <String>{};
    return List.unmodifiable(streams.where((stream) => seen.add(stream.url)));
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
        ShoofliveServer(name: name ?? 'السيرفر ${result.length + 1}', url: url),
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
      r'(?:الحلقة|الحلقه)\s*(?:مترجمة\s*)?(\d+)(?:\s*مترجمة)?',
    ).firstMatch(title);
    if (episode != null) return 'الحلقة ${episode.group(1)} مترجمة';
    final number = RegExp(
      r'\b(?:episode|ep)\s*(\d+)\b',
      caseSensitive: false,
    ).firstMatch(title);
    if (number != null) return 'الحلقة ${number.group(1)} مترجمة';
    return title.isEmpty ? raw.trim() : title;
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

  static List<Movie> parseTurkishSeriesPage(
    String body, {
    required Uri pageUri,
    Uri? identityBaseUri,
  }) {
    final document = html_parser.parse(body);
    final seen = <String>{};
    final movies = <Movie>[];

    for (final article in document.querySelectorAll('.postEp')) {
      final link = article.querySelector('a[href*="/series/"]');
      if (link == null) continue;
      final href = link.attributes['href']?.trim();
      if (href == null || href.isEmpty) continue;

      final title = _firstNonEmpty([
        link.attributes['title'],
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
      if (episodeTitle == null ||
          !_isTranslated(episodeTitle) ||
          _isDubbed(episodeTitle) ||
          _isTrailer(card?.text ?? link.text) ||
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
          title: cleanEpisodeTitle(episodeTitle, seriesTitle: title),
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
