import 'package:dio/dio.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/services/hidden_webview/hidden_webview_bridge.dart';

/// Public catalogue adapter for Shooflive's Turkish series pages.
///
/// The target currently serves server-rendered HTML; no catalog JSON endpoint
/// was observed. Playback remains on the site's embedded player rather than
/// extracting its short-lived media segment URLs.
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

  final Dio _dio;
  final Future<({String body, Uri uri})?> Function(Uri) _browserLoader;

  /// The native HTTP handshake can be reset even when the same public page
  /// opens in a browser. Reuse the app's single headless browser for catalogue
  /// HTML only; never copy browser cookies or disable TLS verification.
  static Future<({String body, Uri uri})?> _loadBrowserHtml(
    Uri requested,
  ) async {
    if (!isShoofliveUrl(requested) || !HiddenWebViewBridge.isSupported) {
      return null;
    }
    final document = await HiddenWebViewBridge.instance.grabDocument(
      requested.toString(),
      timeout: const Duration(seconds: 30),
    );
    final landed = document?.url;
    final body = document?.html;
    if (landed == null ||
        !isShoofliveUrl(landed) ||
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
    for (var attempt = 0; attempt < 3; attempt++) {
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
          if (!isShoofliveUrl(redirected)) {
            throw StateError('Shooflive redirected to an untrusted host');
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
        if (page == null || page.body.isEmpty || !isShoofliveUrl(page.uri)) {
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
    return parseTurkishSeriesPage(fetched.body, pageUri: fetched.uri);
  }

  /// Loads a Shooflive series page and keeps only explicitly translated episodes.
  Future<ContentDetails?> fetchSeriesDetails(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !isShoofliveUrl(uri)) return null;
    final page = await _readHtml(uri);
    if (page == null) return null;
    return parseSeriesDetails(page.body, pageUri: page.uri);
  }

  static List<Movie> parseTurkishSeriesPage(
    String body, {
    required Uri pageUri,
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
      if (!isShoofliveUrl(contentUri) ||
          !contentUri.path.contains('/series/')) {
        continue;
      }
      final identity = _withoutQueryAndFragment(contentUri);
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
      if (!isShoofliveUrl(episodeUri) ||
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

      final serverUri = _serverUri(episodeUri);
      final identity = _withoutQueryAndFragment(serverUri);
      if (!seen.add(identity)) continue;
      final image = card?.querySelector('img');
      final imageCandidate = _imageUrl(image?.attributes);
      episodes.add(
        Episode(
          title: episodeTitle,
          watchUrl: identity,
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

  static bool isShoofliveUrl(Uri uri) {
    if (uri.scheme != 'https' || (uri.hasPort && uri.port != 443)) return false;
    final host = uri.host.toLowerCase();
    // The site rotates its one-label worker host (currently p1.shooflive.cfd;
    // iPhone traffic has also landed on m4.shooflive.buzz). Trust only HTTPS
    // subdomains directly under these observed Shooflive worker zones.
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

  static String? _firstNonEmpty(Iterable<String?> candidates) {
    for (final candidate in candidates) {
      final value = candidate?.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }
}
