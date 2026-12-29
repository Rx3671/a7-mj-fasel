import 'dart:io';
import 'dart:convert';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:fasel_plus/core/models/watch_data.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/core/utils/app_logger.dart';
import 'package:fasel_plus/core/utils/watch_page_parser.dart';

/// Performance-First Scraper for M3U8 Watch Pages.
/// Implements Singleton pattern for TCP Connection Pooling (Keep-Alive).
/// Uses direct dart:io HttpClient for maximum control and speed.
/// Uses pure RegEx parsing to maintain < 5ms processing time (avoiding DOM overhead).
class WatchScraper {
  static final WatchScraper _instance = WatchScraper._internal();
  factory WatchScraper() => _instance;

  late final HttpClient _client;
  final String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  WatchScraper._internal() {
    _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..idleTimeout = const Duration(seconds: 20)
      ..maxConnectionsPerHost = 10;
  }

  // Pre-compiled RegEx patterns for < 5ms parsing performance
  static final RegExp _streamUrlRegex = RegExp(r'''(https?://[^"'\\\s<>]+?\.(?:m3u8|mp4)[^"'\\\s<>]*)''', caseSensitive: false);
  static final RegExp _qualityBtnRegex = RegExp(r'''<[^>]*class=["'][^"']*\bhd_btn\b[^"']*["'][^>]*>(.*?)<\/[^>]*>''', caseSensitive: false, multiLine: true);
  static final RegExp _dataUrlRegex = RegExp(r'''data-url\s*=\s*["']([^"']+)["']''', caseSensitive: false);
  static final RegExp _titleRegex = RegExp(r'''<h1[^>]*>(.*?)<\/h1>|class=["']video-title["'][^>]*>(.*?)<\/h1>''', caseSensitive: false);
  static final RegExp _playbackIdRegex = RegExp(r'''data-playback-id\s*=\s*["']([^"']+)["']|playback["']?\s*[:=]\s*["']([^"']+)["']''', caseSensitive: false);
  static final RegExp _titlePageUrlRegex = RegExp(r'''href\s*=\s*["']([^"']*/title/[^"']*)["']''', caseSensitive: false);
  
  // Extraction regex for Seasons and Episodes (Regex-First)
  static final RegExp _seasonRegex = RegExp(r'''data-season\s*=\s*["']([^"']+)["'][^>]*>(.*?)<\/option>''', caseSensitive: false);
  static final RegExp _episodeRegex = RegExp(r'''<a[^>]*href=["']([^"']*\/episode\/[^"']+)["'][^>]*>(.*?)<\/a>''', caseSensitive: false);
  static final RegExp _downloadRegex = RegExp(
    r'''<a\b[^>]*href\s*=\s*["']([^"']*\.(?:mp4|mkv)[^"']*)["'][^>]*>([\s\S]*?)<\/a>''',
    caseSensitive: false,
  );

  /// Executes a high-speed scrape of the watch page.
  Future<WatchPageData?> fetch(
    String url, {
    String? referer,
    CookieJar? cookieJar,
  }) async {
    final requestStopwatch = Stopwatch()..start();

    try {
      final uri = Uri.parse(url);
      final request = await _client.getUrl(uri);

      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8');
      request.headers.set(HttpHeaders.acceptLanguageHeader, 'ar;q=0.8');
      request.headers.set(HttpHeaders.refererHeader, referer ?? url);
      request.headers.set(HttpHeaders.connectionHeader, 'keep-alive');
      request.headers.set('cache-control', 'no-cache');
      request.headers.set('pragma', 'no-cache');
      request.headers.set('priority', 'u=0, i');
      request.headers.set('Upgrade-Insecure-Requests', '1');
      // Client hints: `HttpClient` emits none, so a browser User-Agent would
      // otherwise arrive without the hint set that belongs to it.
      request.headers.set('sec-fetch-dest', 'document');
      request.headers.set('sec-fetch-mode', 'navigate');
      request.headers.set('sec-fetch-site', 'same-origin');
      request.headers.set('sec-ch-ua', '"Chromium";v="158", "Not.A/Brand";v="24", "Brave";v="158"');
      request.headers.set('sec-ch-ua-platform', '"Windows"');
      request.headers.set('sec-gpc', '1');
      // HttpClient still advertises and auto-decompresses gzip by default even
      // though this scraper sets no explicit Accept-Encoding header. Some
      // FaselPlus responses have been observed as raw-deflate; do not add an
      // explicit deflate negotiation/decoder without a captured, sanitized
      // response fixture and native iOS/Android verification.

      if (cookieJar != null) {
        final cookies = await cookieJar.loadForRequest(uri);
        request.cookies.addAll(cookies);
      }

      final response = await request.close();
      if (response.statusCode != 200) {
        requestStopwatch.stop();
        AppLogger.warning(
          'WatchScraper',
          'HTTP ${response.statusCode} for $url',
        );
        return null;
      }

      final html = await response.transform(utf8.decoder).join();
      requestStopwatch.stop();

      final parseStopwatch = Stopwatch()..start();
      WatchPageData? data;
      try {
        data = _fastParse(html, url);
      } catch (e, st) {
        AppLogger.error('WatchScraper', 'Parse threw for $url', e, st);
        data = null;
      }
      parseStopwatch.stop();
      if (data == null) {
        AppLogger.warning(
          'WatchScraper',
          'No stream in ${html.length} chars for $url',
        );
      } else if ((data.streamUrl ?? '').isEmpty &&
          (data.qualities?.isEmpty ?? true)) {
        final sample = html.replaceAll(RegExp(r'\s+'), ' ');
        AppLogger.warning(
          'WatchScraper',
          'EMPTY-BODY ${sample.substring(0, sample.length > 400 ? 400 : sample.length)}',
        );
        AppLogger.warning(
          'WatchScraper',
          'Parsed but empty (no stream/qualities) from ${html.length} chars; '
          'hasLogin=${html.contains('api/login')} hasTurnstile=${html.contains('cf-turnstile')} '
          'url=$url status=${response.statusCode} final=${response.redirects.isEmpty ? url : response.redirects.last.location}',
        );
      }

      AppLogger.info(
        'WatchScraper',
        'Request completed in ${requestStopwatch.elapsedMilliseconds}ms, Parse: ${parseStopwatch.elapsedMilliseconds}ms'
      );

      return data;
    } catch (e, stack) {
      AppLogger.error('WatchScraper', 'Failed to scrape watch data', e, stack);
      return null;
    }
  }

  WatchPageData? _fastParse(String html, String absUrl) {
    String? streamUrl;
    String? selectedStreamUrl;
    final Map<String, String> qualities = {};

    // 1. Stream Qualities — single-pass regex: captures data-url and label together.
    // Handles both attribute orderings: data-url before/after class.
    // 'selected'/'active' flag within same tag picks the default quality.
    final matches = _qualityBtnRegex.allMatches(html);
    for (final match in matches) {
      final tagHtml = match.group(0)!;
      final label = _clean(match.group(1) ?? '').trim();
      final dataUrl = _dataUrlRegex.firstMatch(tagHtml)?.group(1);
      if (label.isNotEmpty && dataUrl != null) {
        final normalizedUrl = _normalize(dataUrl);
        qualities[label] = normalizedUrl;
        streamUrl ??= normalizedUrl; // first encountered = fallback
        if (tagHtml.contains('selected') || tagHtml.contains('active')) {
          selectedStreamUrl = normalizedUrl; // marked as default by server
        }
      }
    }
    // Prefer the quality explicitly marked selected by the server
    streamUrl = selectedStreamUrl ?? streamUrl;
    streamUrl ??= _normalize(_streamUrlRegex.firstMatch(html)?.group(1));

    // 2. Metadata (Title, PlaybackId)
    final titleMatch = _titleRegex.firstMatch(html);
    final title = _clean(titleMatch?.group(1) ?? titleMatch?.group(2) ?? '').trim();
    final playbackMatch = _playbackIdRegex.firstMatch(html);
    final playbackId = playbackMatch?.group(1) ?? playbackMatch?.group(2) ?? Uri.tryParse(absUrl)?.queryParameters['playback'];

    final titlePageUrlMatch = _titlePageUrlRegex.firstMatch(html);
    final titlePageUrl = _normalize(titlePageUrlMatch?.group(1));

    // 3. Seasons (Regex Extraction)
    final List<Season> seasons = [];
    for (final match in _seasonRegex.allMatches(html)) {
      final id = match.group(1);
      final name = _clean(match.group(2) ?? '').trim();
      if (id != null && name.isNotEmpty) {
        seasons.add(Season(id: id, name: name));
      }
    }

    // 4. Episodes (Regex Extraction)
    final List<Episode> episodes = [];
    for (final match in _episodeRegex.allMatches(html)) {
      final url = match.group(1);
      final rawName = _clean(match.group(2) ?? '').trim();
      if (url != null && rawName.isNotEmpty) {
        episodes.add(Episode(title: rawName, watchUrl: url));
      }
    }

    // 5. Downloads (Regex Extraction)
    final List<DownloadOption> downloads = [];
    final seenDownloads = <String>{};
    for (final match in _downloadRegex.allMatches(html)) {
      final url = _normalize(match.group(1));
      if (url.isEmpty || !seenDownloads.add(url)) continue;
      final label = _clean(match.group(2) ?? '').trim();
      downloads.add(DownloadOption(
        qualityLabel: label.isEmpty ? 'Original' : label,
        downloadUrl: url,
        fileName: 'video.mp4',
      ));
    }

    final bool isDeviceLimit = html.contains('expired.png') ||
        html.contains('لقد وصلت إلى الحد الأقصى') ||
        html.contains('سجل الأجهزة') ||
        html.contains('حذف جهاز');

    if (html.contains('next-episode') || html.contains('watched-button')) {
      final metadata = WatchPageParser.parse(absUrl: absUrl, truncatedHtml: html);
      if (metadata != null) {
        return metadata.copyWith(
          streamUrl: streamUrl,
          playbackId: playbackId,
          title: metadata.title.isEmpty && title.isNotEmpty ? title : null,
          qualities: qualities.isEmpty ? null : qualities,
        );
      }
    }

    return WatchPageData(
      streamUrl: streamUrl,
      isDeviceLimitReached: isDeviceLimit,
      title: title,
      playbackId: playbackId,
      qualities: qualities.isEmpty ? null : qualities,
      seasons: seasons,
      episodes: episodes,
      downloadOptions: downloads,
      titlePageUrl: titlePageUrl.isEmpty ? null : titlePageUrl,
      isPartial: false, // Now we have relatively full data without DOM parser
    );
  }

  String _clean(String text) => text.replaceAll(RegExp(r'<[^>]*>|&nbsp;'), '').trim();

  String _normalize(String? url) {
    if (url == null || url.isEmpty) return '';
    var n = url.trim().replaceAll(r'\/', '/').replaceAll('&amp;', '&');
    if (n.startsWith('//')) return 'https:$n';
    if (!n.startsWith('http')) return '${BaseService.baseUrl}${n.startsWith('/') ? '' : '/'}$n';
    return n.replaceAll('"', '').replaceAll("'", '');
  }
}
