import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:fasel_plus/core/models/watch_data.dart';
import 'package:fasel_plus/core/utils/app_logger.dart';
import 'package:fasel_plus/core/utils/bounded_cache.dart';
import 'package:fasel_plus/services/hidden_webview/hidden_webview_bridge.dart';
import 'package:fasel_plus/services/mirror_quality_extractor.dart';
import 'package:fasel_plus/services/network_client.dart';
import 'package:fasel_plus/services/mirror_index_cache.dart';
import 'package:fasel_plus/services/playback_cache.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';

/// One card from the mirror's search results (`div.postDiv`).
class MirrorResult {
  final String url;
  final String title;
  final bool isSeries;

  const MirrorResult({
    required this.url,
    required this.title,
    required this.isSeries,
  });
}

/// One episode link from a season page (`#epAll a[href*="/episodes/"]`).
class MirrorEpisodeLink {
  final String url;
  final String label;
  final int? number;

  const MirrorEpisodeLink({
    required this.url,
    required this.label,
    this.number,
  });
}

/// One season tile from a series page (`#seasonList .seasonDiv`).
class MirrorSeasonLink {
  final String url;
  final String label;
  final int? number;

  const MirrorSeasonLink({
    required this.url,
    required this.label,
    this.number,
  });
}

/// Resolves playable HLS streams from the FaselHD-style mirror host while
/// `faselplus.ac` remains the metadata source (posters, titles, history).
///
/// Resolution chain on the mirror:
///
/// ```
/// /?s=<title>                              → search results (postDiv)
///   /seasons/<slug>                        → series overview (seasonList / epAll)
///     /series/<slug>-الموسم-N              → season page (epAll)
///       /episodes/<slug>                    → episode page (streamBox)
///   /movies/<slug>                         → movie page (streamBox)
/// /video_player?player_token=<token>        → player page (obfuscated JWPlayer)
///   → MirrorQualityExtractor.parse(html)    → {label: m3u8}
/// ```
///
/// Every hop is cached and de-duplicated because the player may start several
/// resolutions for the same title (prefetch + play + next-episode).
class MirrorStreamService {
  static final MirrorStreamService _instance = MirrorStreamService._internal();
  factory MirrorStreamService() => _instance;
  MirrorStreamService._internal();
  /// Why the last resolution returned nothing, as a short machine-readable hop
  /// trail ("http:challenge webview:no-token").
  ///
  /// Surfaced on the player's error screen: without it the user only sees
  /// "no stream links", which says nothing about which step failed on a device
  /// the developer cannot attach to.
  String _lastFailure = '';
  String get lastFailureReason => _lastFailure;
  void _fail(String reason) {
    _lastFailure = _lastFailure.isEmpty ? reason : ' ';
  }


  /// Content host currently serving the library.
  ///
  /// The FaselHD family rotates its hosts and retired ones answer `403`. The
  /// central domain `fasel-hd.co` `301`s to the current host, so it is the seed;
  /// two mechanisms keep [_base] correct:
  ///  * [_discoverBase] follows that redirect, and
  ///  * [_fetchHtml] adopts the host of any redirect it follows.
  ///
  /// Override the starting host with
  /// `--dart-define=MIRROR_URL=https://webNNNNNx.faselhdx.one`.
  ///
  /// The central domain answers `301` to the current content host, which is the
  /// only reliable way to learn that host: the `webNNNx` names rotate and the
  /// retired ones answer `403`.
  static const String _centralDomain = 'https://fasel-hd.co';
  static const String _defaultBase = 'https://www.faselhd.cc';
  static const String _defaultSeed = _centralDomain;
  static const String _configuredBase = String.fromEnvironment(
    'MIRROR_URL',
    defaultValue: '',
  );
  static const String _seedUrl = String.fromEnvironment(
    'MIRROR_SEED',
    defaultValue: _defaultSeed,
  );

  String _base = _configuredBase.isNotEmpty ? _configuredBase : _defaultBase;
  bool _discoveryDone = false;

  /// Base URL of the mirror renderer (exposed for diagnostics/tests).
  String get baseUrl => _base;

  /// Optional browser session for hosts behind a Cloudflare challenge.
  ///
  /// The challenge is bound to IP + User-Agent, so both values must come from
  /// the *same* browser request on the *same* machine:
  ///
  /// ```
  /// flutter run -d windows \
  ///   --dart-define=MIRROR_COOKIE="cf_clearance=…; __cf_bm=…" \
  ///   --dart-define=MIRROR_UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) …"
  /// ```
  ///
  /// Grab them from Chrome DevTools → Network → the document request →
  /// "Copy as cURL". Without them a challenged host simply falls back to the
  /// faselplus.ac stream.
  static const String _sessionCookie = String.fromEnvironment(
    'MIRROR_COOKIE',
    defaultValue: '',
  );
  static const String _sessionUserAgent = String.fromEnvironment(
    'MIRROR_UA',
    defaultValue: '',
  );

  /// How many player servers to try before giving up (server #01 may be dead).
  static const int _maxPlayerServers = 3;

  final NetworkClient _net = NetworkClient();

  final BoundedCache<String, List<MirrorResult>> _searchCache =
      BoundedCache(maxSize: 60);
  final BoundedCache<String, List<String>> _playerTokenCache =
      BoundedCache(maxSize: 120);
  final BoundedCache<String, Map<String, String>?> _qualitiesCache =
      BoundedCache(maxSize: 200);

  /// How long to stop calling the mirror after a bot-check challenge.
  static const Duration _challengeCooldown = Duration(minutes: 10);

  /// Set when the mirror answers with a Cloudflare JS challenge (title
  /// "Just a moment…"). A plain HTTP client cannot solve it, so every playback
  /// would otherwise burn four doomed requests before falling back.
  DateTime? _challengeUntil;

  bool get _isCoolingDown {
    final until = _challengeUntil;
    if (until == null) return false;
    if (DateTime.now().isBefore(until)) return true;
    // Cooldown over: the host has probably rotated meanwhile, so pick the
    // current one again before the next attempt.
    _challengeUntil = null;
    unawaited(_discoverBase(force: true));
    return false;
  }

  final Map<String, Future<Map<String, String>?>> _inFlight = {};

  /// How many resolutions a real caller is waiting on.
  ///
  /// Prefetch consults this and stands down while it is non-zero, so the hidden
  /// WebView queue serves the user first.
  int _interactiveInFlight = 0;
  bool _prefetchInFlight = false;

  /// When the mirror was last resolved through the rendered WebView.
  ///
  /// That path runs one page at a time and costs 4–12 s per item, so warming
  /// something up while it is in use only delays the episode the user opened.
  DateTime? _lastWebViewUse;

  // ── Public API ──────────────────────────────────────────────────────────────

  /// Mirrors [data]'s stream fields with the mirror's quality buttons.
  ///
  /// [seriesTitleHint] / [subtitleHint] come from the page the player was opened
  /// from (`Movie.title`, `VideoPlayerPage.subtitle`) and make the mirror
  /// lookup reliable even when the watch page's own `<h1>` is just an episode
  /// label.
  ///
  /// Returns [data] untouched when the mirror cannot be matched or resolved, so
  /// the faselplus.ac stream keeps working as a safety net.
  Future<WatchPageData> applyTo(
    WatchPageData data, {
    bool? isSeriesHint,
    String? seriesTitleHint,
    String? subtitleHint,
    String? watchUrlHint,
    int? seasonHint,
    int? episodeHint,
  }) async {
    final stopwatch = Stopwatch()..start();
    try {
      final context = _contextFrom(
        data,
        isSeriesHint,
        seriesTitleHint,
        subtitleHint,
        watchUrlHint: watchUrlHint,
        seasonHint: seasonHint,
        episodeHint: episodeHint,
      );
      if (context == null) {
        AppLogger.debug('Mirror', 'No usable title on page, skipping mirror');
        return data;
      }

      final qualities = await resolveQualities(
        title: context.seriesTitle,
        isSeries: context.isSeries,
        seasonNumber: context.seasonNumber,
        episodeNumber: context.episodeNumber,
      );
      AppLogger.info(
        'Mirror',
        'Key "${context.seriesTitle}" s=${context.seasonNumber} '
        'e=${context.episodeNumber} from=${watchUrlHint ?? "-"}',
      );
      if (qualities == null || qualities.isEmpty) {
        AppLogger.info(
          'Mirror',
          'No mirror stream for "${context.seriesTitle}" '
          '(season=${context.seasonNumber} episode=${context.episodeNumber}) '
          'in ${stopwatch.elapsedMilliseconds}ms — keeping faselplus stream',
        );
        return data;
      }

      // Route the master playlist through the premium edge.
      final premiumQualities = qualities.map(
        (label, url) => MapEntry(label, withPremiumHost(url)),
      );
      final preferred = _preferredStreamUrl(premiumQualities);
      AppLogger.info(
        'Mirror',
        'Resolved ${qualities.length} qualities for "${context.seriesTitle}" '
        'in ${stopwatch.elapsedMilliseconds}ms → ${preferred?.split('/').last}',
      );

      return data.copyWith(streamUrl: preferred, qualities: premiumQualities);
    } catch (e, stack) {
      AppLogger.error('Mirror', 'Mirror resolution failed', e, stack);
      return data;
    }
  }

  /// Solves the Cloudflare challenge in the hidden WebView and adopts its
  /// cookies.
  ///
  /// The bridge could already do both halves of this ([HiddenWebViewBridge
  /// .grabHtml] to clear the challenge, [HiddenWebViewBridge.cookieHeader] to read
  /// the result) but nothing wired them together, so a single challenge disabled
  /// the HTTP path for ten minutes and the WebView fallback ran every time.
  Future<bool> _recoverFromChallenge() async {
    final bridge = HiddenWebViewBridge.instance;
    if (!HiddenWebViewBridge.isSupported) {
      _fail('webview:unsupported');
      return false;
    }
    final stopwatch = Stopwatch()..start();
    try {
      // Bounded: this runs on the playback critical path, and an unbounded wait
      // is what leaves the player sitting on its loading screen. If the challenge
      // is not cleared quickly, the normal WebView resolution below still runs.
      // Loading the host is what lets Cloudflare issue cf_clearance.
      await bridge
          .grabHtml('$_base/', referer: '$_base/')
          .timeout(const Duration(seconds: 12), onTimeout: () => null);
      final cookie = await bridge
          .cookieHeader('$_base/')
          .timeout(const Duration(seconds: 8), onTimeout: () => '');
      if (cookie.isEmpty) {
        _fail('webview:no-cookie');
        return false;
      }
      useBrowserSession(cookie: cookie);
      await _persistClearance(cookie);
      AppLogger.warning(
        'Mirror',
        'Clearance recovered through WebView in '
        '${stopwatch.elapsedMilliseconds}ms, HTTP path re-enabled',
      );
      return true;
    } catch (error) {
      _fail('webview:recover-failed');
      AppLogger.warning('Mirror', 'Clearance recovery failed: $error');
      return false;
    }
  }

  /// Stores the harvested cookie so the next launch starts already clear.
  Future<void> _persistClearance(String cookie) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('mirror_cookie', cookie);
    } catch (e) {
      AppLogger.warning('Mirror', 'Could not persist clearance: $e');
    }
  }

  /// Receives a browser session obtained by the hidden WebView after it solved
  /// the Cloudflare challenge, so the fast HTTP path can keep working.
  ///
  /// Clears the challenge cooldown and cached pages, because everything fetched
  /// before the session existed was either a challenge page or empty.
  void useBrowserSession({required String cookie, String? userAgent}) {
    final normalizedCookie = cookie.trim();
    if (normalizedCookie.isEmpty) return;
    _cookieOverride = normalizedCookie;
    final normalizedAgent = userAgent?.trim();
    if (normalizedAgent != null && normalizedAgent.isNotEmpty) {
      _userAgentOverride = normalizedAgent;
    }
    _overridesLoaded = true;
    _challengeUntil = null;
    _searchCache.clear();
    _playerTokenCache.clear();
    _qualitiesCache.clear();
    AppLogger.info('Mirror', 'Browser session accepted, HTTP path re-enabled');
  }

  /// True while the host is rate-limiting/challenging this client.
  bool get isCoolingDown => _isCoolingDown;

  /// Full resolution for a title. Returns `{label: absolute m3u8 url}`.
  ///
  /// Lookup order, cheapest first: in-process map → on-disk cache (valid for
  /// [PlaybackCache.ttl]) → network chain. A prefetch pass fills both, so the
  /// player normally starts with zero mirror requests.
  ///
  /// [interactive] marks a real caller that is waiting on the result; prefetch
  /// passes false. It only affects whether other prefetches stand down.
  Future<Map<String, String>?> resolveQualities({
    required String title,
    required bool isSeries,
    int? seasonNumber,
    int? episodeNumber,
    bool interactive = true,
  }) {
    final query = _searchQuery(title);
    if (query.isEmpty) return Future.value(null);

    final cacheKey = [
      isSeries ? 's' : 'm',
      _normalize(title),
      isSeries ? (seasonNumber ?? 1) : 0,
      isSeries ? (episodeNumber ?? 1) : 0,
    ].join('|');

    if (_qualitiesCache.containsKey(cacheKey)) {
      return Future.value(_qualitiesCache.get(cacheKey));
    }
    final pending = _inFlight[cacheKey];
    if (pending != null) return pending;

    if (interactive) _interactiveInFlight++;

    final future = () async {
      // Disk cache first: the signed URLs stay valid for hours, so a re-open or
      // a prefetched episode needs no mirror request at all.
      final stored = await PlaybackCache.instance.get(cacheKey);
      if (stored != null && stored.isNotEmpty) {
        AppLogger.info(
          'Mirror',
          'Disk cache hit for "$title" s${seasonNumber ?? 1} e${episodeNumber ?? 1}',
        );
        _qualitiesCache.put(cacheKey, stored);
        return stored;
      }

      final result = await _resolveUncached(
        query: query,
        isSeries: isSeries,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
      );
      _qualitiesCache.put(cacheKey, result);
      if (result != null && result.isNotEmpty) {
        await PlaybackCache.instance.put(cacheKey, result);
      }
      return result;
    }().whenComplete(() {
      _inFlight.remove(cacheKey);
      if (interactive && _interactiveInFlight > 0) _interactiveInFlight--;
    });

    _inFlight[cacheKey] = future;
    return future;
  }

  /// Warms the stream for an item in the background.
  ///
  /// Safe to call often, but deliberately conservative: the hidden WebView runs
  /// one page at a time, so a prefetch that starts while the user is waiting for
  /// a stream takes the queue slot and multiplies the wait. Measured damage from
  /// an ungated prefetch: three concurrent chains made a single episode take
  /// 39.8 s instead of ~7.5 s. Therefore a prefetch runs only when
  ///
  ///  * no interactive resolution is in flight, and
  ///  * no other prefetch is running.
  ///
  /// A skipped prefetch costs nothing; the item simply resolves on demand.
  Future<void> prefetch({
    required String title,
    required bool isSeries,
    int? seasonNumber,
    int? episodeNumber,
  }) async {
    if (title.trim().isEmpty) return;

    // Interactive work always has priority; drop this warm-up instead of
    // competing with the episode the user is actually opening.
    if (_interactiveInFlight > 0) {
      AppLogger.debug('Mirror', 'Prefetch skipped (interactive work active)');
      return;
    }
    if (_prefetchInFlight) {
      AppLogger.debug('Mirror', 'Prefetch skipped (one already running)');
      return;
    }

    // A host that is challenging us will not answer a warm-up either.
    if (_isCoolingDown) return;

    // While the rendered path is in play, a warm-up would hold the single
    // WebView queue and delay the episode the user is actually waiting for.
    // Measured: that contention turned a 7 s open into 39 s.
    final lastWebView = _lastWebViewUse;
    if (lastWebView != null &&
        DateTime.now().difference(lastWebView) < const Duration(minutes: 5)) {
      AppLogger.debug('Mirror', 'Prefetch skipped (WebView path in use)');
      return;
    }

    _prefetchInFlight = true;
    try {
      await resolveQualities(
        title: title,
        isSeries: isSeries,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        interactive: false,
      );
    } catch (e) {
      AppLogger.debug('Mirror', 'Prefetch skipped for "$title": $e');
    } finally {
      _prefetchInFlight = false;
    }
  }

  /// True when the item's qualities are already known (memory or disk).
  Future<bool> isWarm({
    required String title,
    required bool isSeries,
    int? seasonNumber,
    int? episodeNumber,
  }) async {
    final cacheKey = [
      isSeries ? 's' : 'm',
      _normalize(title),
      isSeries ? (seasonNumber ?? 1) : 0,
      isSeries ? (episodeNumber ?? 1) : 0,
    ].join('|');
    if (_qualitiesCache.containsKey(cacheKey)) return true;
    return PlaybackCache.instance.has(cacheKey);
  }

  /// Single URL for callers that only need something playable.
  Future<String?> resolveStreamUrl({
    required String title,
    required bool isSeries,
    int? seasonNumber,
    int? episodeNumber,
  }) async {
    final qualities = await resolveQualities(
      title: title,
      isSeries: isSeries,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
    );
    if (qualities == null || qualities.isEmpty) return null;
    final preferred = _preferredStreamUrl(
      qualities.map((k, v) => MapEntry(k, withPremiumHost(v))),
    );
    return preferred;
  }

  /// Parses the season/episode numbers out of an Arabic watch-page title.
  ///
  /// Handles `الموسم الاول – الحلقة 3`, `الموسم 2 - الحلقة 12`, and bare
  /// `الحلقة 5` (season assumed to be [defaultSeason]).
  static ({int? season, int? episode}) parseEpisodeMarkers(
    String text, {
    int? defaultSeason,
  }) {
    final seasonMatch = RegExp(
      r'الموسم[\s\-–]+([^\s\-–]+)',
    ).firstMatch(text);
    final episodeMatch = RegExp(
      r'الحلقة[\s\-–]+([^\s\-–]+)',
    ).firstMatch(text);

    return (
      season: _arabicNumber(seasonMatch?.group(1)) ?? defaultSeason,
      episode: _arabicNumber(episodeMatch?.group(1)),
    );
  }

  /// Strips season/episode/quality noise so the mirror search matches the show.
  static String searchTitleFrom(String text) {
    var value = text;
    value = value.replaceAll(
      RegExp(r'\s*(?:الموسم|موسم)\s+[^\s\-–]+.*$'),
      '',
    );
    value = value.replaceAll(RegExp(r'\s*(?:الحلقة|حلقة)\s+[^\s\-–]+.*$'), '');
    // `\b` is ASCII-only, so match on whitespace boundaries for Arabic words.
    value = value.replaceAll(
      RegExp(
        r'(?:^|\s)(?:مترجم|مدبلج|كامل|اون لاين|أون لاين|بجودة|WEB-DL|HD|FHD)(?=\s|$)',
        caseSensitive: false,
      ),
      ' ',
    );
    value = value.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    // Never let a prefix strip the whole title.
    return value.isEmpty ? text.trim() : value;
  }

  // ── Resolution steps ────────────────────────────────────────────────────────

  Future<Map<String, String>?> _resolveUncached({
    required String query,
    required bool isSeries,
    int? seasonNumber,
    int? episodeNumber,
  }) async {
    _lastFailure = '';
    if (_isCoolingDown) {
      _fail('cooldown');
      // A challenge is exactly why we are cooling down, and the hidden WebView is
      // the one client that can clear it. Harvest its clearance cookie and hand
      // it to the HTTP path — otherwise the cooldown can never end and every play
      // fails with "no stream links" for the rest of the session.
      if (await _recoverFromChallenge()) {
        _lastFailure = '';
      }
    }

    // Fast path: plain HTTP + the static deobfuscator.
    if (!_isCoolingDown) {
      var viaHttp = await _resolveViaHttp(
        query: query,
        isSeries: isSeries,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
      );
      if (viaHttp != null && viaHttp.isNotEmpty) return viaHttp;

      // The host family rotates. Ask the stable entry domain where the library
      // lives now, and retry over HTTP before paying for the WebView fallback.
      final previousBase = _base;
      if (await _discoverBase(force: true) && _base != previousBase) {
        _searchCache.clear();
        _playerTokenCache.clear();
        viaHttp = await _resolveViaHttp(
          query: query,
          isSeries: isSeries,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
        );
        if (viaHttp != null && viaHttp.isNotEmpty) return viaHttp;
      }
    }

    // Slow but challenge-proof path: render the pages in the hidden WebView,
    // which runs the real Cloudflare JS and hands back the injected buttons.
    return _resolveViaWebView(
      query: query,
      isSeries: isSeries,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
    );
  }

  Future<Map<String, String>?> _resolveViaHttp({
    required String query,
    required bool isSeries,
    int? seasonNumber,
    int? episodeNumber,
  }) async {
    final pageUrl = await _findContentPage(query, isSeries: isSeries);
    if (pageUrl == null) {
      _fail('http:no-search-match');
      AppLogger.warning('Mirror', 'Search had no ${isSeries ? 'series' : 'movie'} match for "$query"');
      return null;
    }

    final String? targetPageUrl;
    if (isSeries) {
      targetPageUrl = await _episodePageUrl(
        seriesUrl: pageUrl,
        seasonNumber: seasonNumber ?? 1,
        episodeNumber: episodeNumber ?? 1,
      );
    } else {
      targetPageUrl = pageUrl;
    }
    if (targetPageUrl == null) {
      AppLogger.warning('Mirror', 'No episode page for "$query" s$seasonNumber e$episodeNumber');
      return null;
    }

    final tokens = await _playerTokens(targetPageUrl);
    if (tokens.isEmpty) {
      _fail('http:no-token');
      AppLogger.warning(
        'Mirror',
        'No player token on $targetPageUrl — page shape changed or blocked',
      );
      return null;
    }

    var html = await _get(playerUrl: tokens.first, referer: targetPageUrl);

    // The host occasionally answers with its own wait page instead of the
    // player. Folding 97 KB of a wait page finds nothing, and the old code then
    // paid for the next server (~1.2 s) or the WebView (4–12 s). One short
    // retry on the same token is much cheaper than either.
    if (html != null && looksLikeWaitPage(html)) {
      AppLogger.info('Mirror', 'Wait page on player page, retrying once');
      await Future<void>.delayed(const Duration(milliseconds: 700));
      html = await _get(playerUrl: tokens.first, referer: targetPageUrl);
      if (html != null && looksLikeWaitPage(html)) {
        AppLogger.warning(
          'Mirror',
          'Wait page persisted on player page (${html.length} chars)',
        );
        html = null;
      }
    }

    if (html != null) {
      final parsed = await _parseQualitiesOffThread(html);
      if (parsed.isNotEmpty) return parsed;
    }

    // Server #01 may be broken; try the remaining watch servers.
    for (final token in tokens.skip(1).take(_maxPlayerServers - 1)) {
      final html2 = await _get(playerUrl: token, referer: targetPageUrl);
      if (html2 == null) continue;
      final parsed = await _parseQualitiesOffThread(html2);
      if (parsed.isNotEmpty) return parsed;
    }
    return null;
  }

  /// Deobfuscating a large player page is CPU-bound (hundreds of ms), so it runs
  /// on a worker isolate instead of the frame-producing one.
  Future<Map<String, String>> _parseQualitiesOffThread(String html) async {
    if (kIsWeb) return MirrorQualityExtractor.parse(html);
    try {
      return await Isolate.run(
        () => MirrorQualityExtractor.parse(html),
      ).timeout(
        const Duration(seconds: 10),
        onTimeout: () => const <String, String>{},
      );
    } catch (_) {
      // Isolates unavailable or crashed mid-way: do not lose the stream.
      return MirrorQualityExtractor.parse(html);
    }
  }

  /// Same chain as [_resolveViaHttp], but every hop is rendered inside the
  /// hidden WebView so Cloudflare's JavaScript challenge is solved for us.
  ///
  /// The rendered player page already contains the injected
  /// `<button class="hd_btn" data-url="…">` markup, so the static
  /// deobfuscator is not needed on this path at all.
  Future<Map<String, String>?> _resolveViaWebView({
    required String query,
    required bool isSeries,
    int? seasonNumber,
    int? episodeNumber,
  }) async {
    final bridge = HiddenWebViewBridge.instance;
    if (!HiddenWebViewBridge.isSupported) {
      _fail('webview:unsupported');
      AppLogger.warning(
        'Mirror',
        'WebView bridge unsupported on ${defaultTargetPlatform.name}, '
        'no fallback left',
      );
      return null;
    }

    final stopwatch = Stopwatch()..start();
    _lastWebViewUse = DateTime.now();
    try {
      // 0. Disk index first. Each rendered hop costs 1.5–4 s, so starting from
      //    a known episode URL removes up to three of them.
      String? targetPageUrl;
      if (isSeries) {
        final pageUrl = await MirrorIndexCache.instance.contentPage(
          's|$query',
        );
        if (pageUrl != null) {
          final indexed = await MirrorIndexCache.instance.episodes(
            pageUrl,
            seasonNumber ?? 1,
          );
          if (indexed != null) {
            targetPageUrl = _pickEpisodeUrl(indexed, episodeNumber ?? 1);
            if (targetPageUrl != null) {
              AppLogger.info(
                'Mirror',
                'WebView starting from indexed episode page '
                '(${stopwatch.elapsedMilliseconds}ms)',
              );
            }
          }
        }
      }

      if (targetPageUrl == null) {
        // 1. Search results.
        final searchHtml = await bridge.grabHtml(
          '$_base/?s=${Uri.encodeQueryComponent(query)}',
          referer: '$_base/',
        );
        if (searchHtml == null) {
          _fail('webview:search-null');
          return null;
        }
        final results = _parseSearchResults(searchHtml);
        if (results.isNotEmpty) _searchCache.put(query, results);
        final pageUrl = _bestMatch(
          results.where((r) => r.isSeries == isSeries).toList(),
          query,
        )?.url;
        if (pageUrl == null) {
          AppLogger.info('Mirror', 'WebView search found no match for "$query"');
          return null;
        }
        await MirrorIndexCache.instance.putContentPage(
          '${isSeries ? 's' : 'm'}|$query',
          pageUrl,
        );

        // 2. Series → season → episode page, or the movie page directly.
        targetPageUrl = pageUrl;
        if (isSeries) {
          final seriesHtml = await bridge.grabHtml(pageUrl, referer: '$_base/');
          if (seriesHtml == null) {
            _fail('webview:series-null');
            return null;
          }
          final seasons = _parseSeasonLinks(seriesHtml);
          var episodes = seasons.length > 1
              ? const <MirrorEpisodeLink>[]
              : _parseEpisodeLinks(seriesHtml);
          if (episodes.isEmpty) {
            final season = _pickSeason(seasons, seasonNumber ?? 1);
            if (season != null) {
              final seasonHtml = await bridge.grabHtml(
                season.url,
                referer: pageUrl,
              );
              if (seasonHtml != null) episodes = _parseEpisodeLinks(seasonHtml);
            }
          }
          if (episodes.isNotEmpty) {
            await MirrorIndexCache.instance.putEpisodes(
              pageUrl,
              seasonNumber ?? 1,
              episodes,
            );
          }
          targetPageUrl = _pickEpisodeUrl(episodes, episodeNumber ?? 1);
        }
      }

      if (targetPageUrl == null) {
        AppLogger.info(
          'Mirror',
          'WebView has no page for "$query" s$seasonNumber e$episodeNumber',
        );
        return null;
      }

      // 3. Episode/movie page → player tokens → rendered quality buttons.
      final pageHtml = await bridge.grabHtml(
        targetPageUrl,
        referer: '$_base/',
      );
      if (pageHtml == null) {
        _fail('webview:page-null');
        return null;
      }
      final tokens = _extractPlayerTokens(pageHtml);
      if (tokens.isEmpty) return null;
      _playerTokenCache.put(targetPageUrl, tokens);

      for (final token in tokens.take(_maxPlayerServers)) {
        final qualities = await bridge.grabQualityButtons(token);
        if (qualities == null || qualities.isEmpty) {
          _fail('webview:no-buttons');
          continue;
        }
        AppLogger.info(
          'Mirror',
          'WebView resolved ${qualities.length} qualities for "$query" '
          '(${stopwatch.elapsedMilliseconds}ms)',
        );
        return qualities;
      }
      return null;
    } catch (error, stack) {
      AppLogger.error('Mirror', 'WebView resolution failed for "$query"', error, stack);
      return null;
    }
  }

  /// Resolves the current `webNNNx` content host from the stable entry domain
  /// (which redirects to it). Cheap, cached per session, and safe to call again
  /// with [force] when a host starts answering with a bot check.
  Future<bool> _discoverBase({bool force = false}) async {
    if (_discoveryDone && !force) return true;
    // Superseded only after a real success below: a first failed attempt (slow
    // seed, offline at launch) must not disable discovery for the whole session.
    try {
      final response = await _net.get(
        '$_seedUrl/',
        isFullUrl: true,
        headers: const {
          'Accept': 'text/html,application/xhtml+xml;q=0.9,*/*;q=0.8',
        },
      );
      if (!response.isSuccess) {
        AppLogger.warning(
          'Mirror',
          'Host discovery: HTTP ${response.statusCode} from $_seedUrl',
        );
        return false;
      }
      final uri = Uri.tryParse(response.url);
      if (uri == null || uri.host.isEmpty) return false;
      final origin = '${uri.scheme}://${uri.host}';
      if (origin != _base) {
        AppLogger.info('Mirror', 'Host rotated: $_base → $origin');
        _base = origin;
      }
      _discoveryDone = true;
      return true;
    } catch (error) {
      AppLogger.warning('Mirror', 'Host discovery failed: $error');
      return false;
    }
  }

  /// `/?s=<query>` → best matching page URL for the requested content type.
  ///
  /// The result is stored on disk: the search hop (~1 s) only answers "where is
  /// this title", and that answer is stable for hours.
  Future<String?> _findContentPage(
    String query, {
    required bool isSeries,
  }) async {
    final indexKey = '${isSeries ? 's' : 'm'}|$query';
    final cachedPage = await MirrorIndexCache.instance.contentPage(indexKey);
    if (cachedPage != null) return cachedPage;

    Future<String?> attempt(String term) async {
      final results = await _search(term);
      final candidates = results.where((r) => r.isSeries == isSeries).toList();
      return _bestMatch(candidates, term)?.url;
    }

    final direct = await attempt(query);
    if (direct != null) {
      await MirrorIndexCache.instance.putContentPage(indexKey, direct);
      return direct;
    }

    // Titles usually start with "مسلسل"/"فيلم"; those words make the mirror's
    // search noisier, so retry on the bare name before giving up.
    final bare = _stripTypePrefix(query);
    if (bare.isNotEmpty && bare != query) {
      final retry = await attempt(bare);
      if (retry != null) {
        await MirrorIndexCache.instance.putContentPage(indexKey, retry);
      }
      return retry;
    }
    return null;
  }

  static String _stripTypePrefix(String query) => query
      .replaceFirst(
        RegExp(r'^(?:مسلسل|فيلم|مسلسلة|برنامج|انمي|أنمي)\s+'),
        '',
      )
      .trim();

  Future<List<MirrorResult>> _search(String query) async {
    final cached = _searchCache.get(query);
    if (cached != null) return cached;

    final url = '$_base/?s=${Uri.encodeQueryComponent(query)}';
    final html = await _fetchHtml(url, referer: '$_base/');
    if (html == null) return const [];

    final results = _parseSearchResults(html);
    _searchCache.put(query, results);
    AppLogger.info('Mirror', 'Search "$query" → ${results.length} results');
    return results;
  }

  /// True when [html] is the host's "please wait" interstitial rather than a
  /// real page.
  ///
  /// Observed: it carries the title `لحظة…` and is far shorter than a real player
  /// page (~45 000 vs ~97 000 chars). Width alone is not reliable across page
  /// types, so the title decides and the length is only a secondary signal.
  /// Exposed for tests — the cost of getting this wrong is a wasted fold.
  static bool looksLikeWaitPage(String html) {
    if (html.isEmpty) return true;
    final title = RegExp(
      r'<title[^>]*>([\s\S]{0,200}?)</title>',
      caseSensitive: false,
    ).firstMatch(html)?.group(1)?.trim().toLowerCase() ?? '';

    if (title.isNotEmpty && _waitPageTitle.hasMatch(title)) return true;

    // No title at all and a small body: nothing usable is in there.
    if (title.isEmpty && html.length < 20000) return true;
    return false;
  }

  static final RegExp _waitPageTitle = RegExp(
    r'لحظة|جاري التحقق|جارٍ التحقق|يتم التحقق|انتظر|تحقق من أنك|'
    r'just a moment|checking your browser|verify you are human|attention required',
    caseSensitive: false,
  );

  /// Series page → season page → episode page URL for (season, episode).
  ///
  /// The episode list of a season is indexed on disk after the first resolve, so
  /// later episodes of the same season skip both the overview and the season
  /// page: two requests instead of four.
  Future<String?> _episodePageUrl({
    required String seriesUrl,
    required int seasonNumber,
    required int episodeNumber,
  }) async {
    final indexed = await MirrorIndexCache.instance.episodes(
      seriesUrl,
      seasonNumber,
    );
    if (indexed != null) {
      final url = _pickEpisodeUrl(indexed, episodeNumber);
      if (url != null) {
        AppLogger.debug(
          'Mirror',
          'Episode index hit for s$seasonNumber e$episodeNumber',
        );
        return url;
      }
    }

    final seriesHtml = await _fetchHtml(seriesUrl, referer: '$_base/');
    if (seriesHtml == null) return null;

    // The overview page lists the active season's episodes inline; when the
    // show has several seasons, the requested one needs its own page.
    final seasons = _parseSeasonLinks(seriesHtml);
    var episodes = seasons.length > 1
        ? const <MirrorEpisodeLink>[]
        : _parseEpisodeLinks(seriesHtml);

    if (episodes.isEmpty) {
      final season = _pickSeason(seasons, seasonNumber);
      if (season != null) {
        final seasonHtml = await _fetchHtml(season.url, referer: seriesUrl);
        if (seasonHtml != null) {
          episodes = _parseEpisodeLinks(seasonHtml);
        }
      }
    }
    if (episodes.isEmpty) return null;

    await MirrorIndexCache.instance.putEpisodes(
      seriesUrl,
      seasonNumber,
      episodes,
    );
    return _pickEpisodeUrl(episodes, episodeNumber);
  }

  /// Picks the requested episode from a parsed list: by Arabic/Latin number
  /// first, then by position (the list is ordered ascending).
  static String? _pickEpisodeUrl(
    List<MirrorEpisodeLink> episodes,
    int episodeNumber,
  ) {
    for (final episode in episodes) {
      if (episode.number == episodeNumber) return episode.url;
    }
    if (episodeNumber >= 1 && episodeNumber <= episodes.length) {
      return episodes[episodeNumber - 1].url;
    }
    return null;
  }

  /// Episode/movie page → ordered `/video_player?player_token=…` URLs.
  Future<List<String>> _playerTokens(String pageUrl) async {
    final cached = _playerTokenCache.get(pageUrl);
    if (cached != null) return cached;

    final html = await _fetchHtml(pageUrl, referer: '$_base/');
    if (html == null) return const [];

    final tokens = _extractPlayerTokens(html);
    _playerTokenCache.put(pageUrl, tokens);
    AppLogger.debug('Mirror', 'Page ${Uri.parse(pageUrl).path} → ${tokens.length} watch servers');
    return tokens;
  }

  /// Extracts the watch-server URLs (`/video_player?player_token=…`) from a
  /// rendered episode/movie page. Used by both the HTTP and WebView paths.
  List<String> _extractPlayerTokens(String html) {
    final tokens = <String>[];
    final seen = <String>{};
    for (final match in RegExp(
      r'''video_player\?player_token=([^'"\s<>\\]+)''',
    ).allMatches(html)) {
      final token = _unescapeHtml(match.group(1)!);
      if (seen.add(token)) {
        tokens.add('$_base/video_player?player_token=$token');
      }
    }
    return tokens;
  }

  Future<String?> _get({required String playerUrl, required String referer}) {
    return _fetchHtml(playerUrl, referer: referer);
  }

  Future<String?> _fetchHtml(String url, {String? referer}) async {
    await _loadSessionOverrides();
    final response = await _net.get(
      url,
      isFullUrl: true,
      referer: referer,
      headers: {
        'Accept': 'text/html,application/xhtml+xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'ar,en-US;q=0.9,en;q=0.8',
        if (_cookie.isNotEmpty) 'Cookie': _cookie,
        if (_userAgent.isNotEmpty) 'User-Agent': _userAgent,
      },
    );
    if (!response.isSuccess) {
      if (_looksLikeChallenge(response.statusCode, response.data)) {
        _challengeUntil = DateTime.now().add(_challengeCooldown);
        AppLogger.warning(
          'Mirror',
          _cookie.isEmpty
              ? 'Bot check on $_base — pausing mirror for '
                    '${_challengeCooldown.inMinutes}m and keeping faselplus '
                    'streams (set mirror_cookie / mirror_ua in shared '
                    'preferences, or MIRROR_COOKIE / MIRROR_UA at build time)'
              : 'Bot check on $_base even with a session cookie — it is '
                    'stale or bound to another user agent',
        );
      } else {
        AppLogger.warning('Mirror', 'HTTP ${response.statusCode} for $url');
      }
      return null;
    }

    // If the family rotated hosts mid-flight, keep using the new one.
    final finalUri = Uri.tryParse(response.url);
    final finalHost = finalUri?.host ?? '';
    const familySuffixes = ['faselhdx.one', 'faselhd.cc', 'fasel-hd.co'];
    if (finalHost.isNotEmpty &&
        familySuffixes.any(finalHost.endsWith) &&
        finalHost != (Uri.tryParse(_base)?.host ?? '')) {
      final origin = '${finalUri!.scheme}://$finalHost';
      AppLogger.info('Mirror', 'Adopting redirect host: $_base → $origin');
      _base = origin;
    }
    return response.data;
  }

  /// Session overrides resolved from shared preferences, so a Cloudflare
  /// `cf_clearance` cookie can be pasted without rebuilding the app
  /// (preference keys: `mirror_cookie`, `mirror_ua`).
  String? _cookieOverride;
  String? _userAgentOverride;
  bool _overridesLoaded = false;

  String get _cookie => _cookieOverride ?? _sessionCookie;
  String get _userAgent => _userAgentOverride ?? _sessionUserAgent;

  Future<void> _loadSessionOverrides() async {
    if (_overridesLoaded) return;
    _overridesLoaded = true;

    // 1. Runtime environment (desktop): lets a session be pasted into the
    //    terminal that launches the app, with no rebuild.
    final envCookie = _envValue('MIRROR_COOKIE');
    if (envCookie.isNotEmpty) _cookieOverride = envCookie;
    final envUserAgent = _envValue('MIRROR_UA');
    if (envUserAgent.isNotEmpty) _userAgentOverride = envUserAgent;

    // 2. Shared preferences: same data, persisted for the next launches.
    try {
      final prefs = await SharedPreferences.getInstance();
      final cookie = prefs.getString('mirror_cookie')?.trim();
      if (cookie != null && cookie.isNotEmpty) _cookieOverride = cookie;
      final userAgent = prefs.getString('mirror_ua')?.trim();
      if (userAgent != null && userAgent.isNotEmpty) {
        _userAgentOverride = userAgent;
      }
    } catch (_) {
      // Preferences unavailable — keep the environment/build-time values.
    }
  }

  static String _envValue(String name) {
    try {
      return Platform.environment[name]?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Cloudflare's managed challenge page: unsolvable without a JS engine.
  static bool _looksLikeChallenge(int status, String body) {
    if (status != 403 && status != 503) return false;
    return body.contains('Just a moment') ||
        body.contains('cf_chl') ||
        body.contains('challenge-platform');
  }

  // ── Parsing ─────────────────────────────────────────────────────────────────

  List<MirrorResult> _parseSearchResults(String html) {
    final results = <MirrorResult>[];
    final hrefRegex = RegExp(r'''href="([^"]+)"''');
    final titleRegex = RegExp(r'''<div class="h1">([\s\S]{0,200}?)</div>''');

    // Split on the card class instead of a fixed-size window: some cards carry
    // extra chips (quality, genres, IMDb, views) before the title.
    for (final segment in html.split('class="postDiv').skip(1)) {
      final href = hrefRegex.firstMatch(segment)?.group(1);
      if (href == null) continue;
      final title = _cleanText(titleRegex.firstMatch(segment)?.group(1) ?? '');
      if (title.isEmpty) continue;

      final absolute = _absoluteUrl(href);
      final isSeries =
          absolute.contains('/seasons/') || absolute.contains('/series/');
      final isMovie = absolute.contains('/movies/');
      if (!isSeries && !isMovie) continue;

      results.add(
        MirrorResult(url: absolute, title: title, isSeries: isSeries),
      );
    }
    return results;
  }

  List<MirrorEpisodeLink> _parseEpisodeLinks(String html) {
    final episodes = <MirrorEpisodeLink>[];
    final seen = <String>{};
    final regex = RegExp(
      r'''href="((?:https?://[^/"]+)?/episodes/[^"]+)"[^>]*>([\s\S]{0,200}?)</a>''',
    );
    for (final match in regex.allMatches(html)) {
      final url = _absoluteUrl(match.group(1)!);
      if (!seen.add(url)) continue;
      final label = _cleanText(match.group(2) ?? '');
      final number = _arabicNumber(
        RegExp(r'الحلقة\s+([^\s\-–]+)').firstMatch(label)?.group(1),
      );
      episodes.add(
        MirrorEpisodeLink(url: url, label: label, number: number),
      );
    }
    return episodes;
  }

  List<MirrorSeasonLink> _parseSeasonLinks(String html) {
    final seasons = <MirrorSeasonLink>[];
    // `onclick="window.location.href = '…'"` on each season tile.
    final urlRegex = RegExp(
      "window\\.location\\.href\\s*=\\s*'([^']+)'",
    );
    final titleRegex = RegExp(r'''<div class="title">([\s\S]{0,200}?)</div>''');

    for (final segment in html.split('class="seasonDiv').skip(1)) {
      final rawUrl = urlRegex.firstMatch(segment)?.group(1);
      if (rawUrl == null) continue;
      final label = _cleanText(titleRegex.firstMatch(segment)?.group(1) ?? '');
      seasons.add(
        MirrorSeasonLink(
          url: _absoluteUrl(rawUrl),
          label: label,
          number: _arabicNumber(
            RegExp(r'(\d+)').firstMatch(label)?.group(1) ??
                RegExp(r'موسم\s+(\S+)').firstMatch(label)?.group(1),
          ),
        ),
      );
    }
    return seasons;
  }

  MirrorSeasonLink? _pickSeason(List<MirrorSeasonLink> seasons, int number) {
    if (seasons.isEmpty) return null;
    for (final season in seasons) {
      if (season.number == number) return season;
    }
    if (number >= 1 && number <= seasons.length) return seasons[number - 1];
    return null;
  }

  // ── Context extraction ──────────────────────────────────────────────────────

  _MirrorContext? _contextFrom(
    WatchPageData data,
    bool? isSeriesHint,
    String? seriesTitleHint,
    String? subtitleHint, {
    String? watchUrlHint,
    int? seasonHint,
    int? episodeHint,
  }) {
    final title = seriesTitleHint ?? data.title;
    if (title.trim().isEmpty) return null;

    final markerText = [
      data.title,
      data.subtitle ?? '',
      subtitleHint ?? '',
    ].join(' ');
    final markers = parseEpisodeMarkers(markerText);

    // The watch URL carries the ids that identify the exact episode, and it is
    // far more reliable than the text markers: faselplus' watch page is a shell
    // with no episode labels, so text alone collapsed every episode onto
    // `الحلقة 1` and the mirror cache served the wrong stream.
    final fromUrl = _markersFromUrl(watchUrlHint ?? data.titlePageUrl);
    final seasonRaw = seasonHint ?? markers.season ?? fromUrl.season;
    final episodeRaw = episodeHint ?? markers.episode ?? fromUrl.episode;

    var isSeries =
        isSeriesHint ?? (data.seasons.isNotEmpty || data.episodes.isNotEmpty);
    if (!isSeries) {
      // Episode-shaped titles, or any episode id, are a strong series signal.
      isSeries = RegExp(r'الحلقة|الموسم').hasMatch(markerText) ||
          episodeRaw != null;
    }

    int? episodeNumber = episodeRaw;
    if (isSeries && episodeNumber == null && data.episodes.isNotEmpty) {
      final index = data.episodes.indexWhere(
        (e) => e.watchUrl.isNotEmpty && data.title.contains(e.title),
      );
      if (index >= 0) episodeNumber = index + 1;
    }

    return _MirrorContext(
      seriesTitle: searchTitleFrom(title),
      isSeries: isSeries,
      seasonNumber: isSeries ? (seasonRaw ?? 1) : null,
      episodeNumber: isSeries ? (episodeNumber ?? 1) : null,
    );
  }

  /// Episode/season numbers taken from the watch URL.
  ///
  /// `episode_id` / `season_id` are the exact identifiers the site itself uses;
  /// the trailing `الحلقة N` slug segment is the fallback.
  static ({int? season, int? episode}) _markersFromUrl(String? url) {
    if (url == null || url.isEmpty) return (season: null, episode: null);

    // Slugs separate words with `-`, so normalise them to spaces before the
    // Arabic markers can match (`…-الحلقة-3`).
    final decoded = Uri.decodeFull(url).replaceAll(RegExp(r'[-–_]'), ' ');
    final markers = parseEpisodeMarkers(decoded);
    return (season: markers.season, episode: markers.episode);
  }

  /// Picks the best search hit: exact normalized title wins, otherwise the
  /// highest token-overlap score above a floor.
  MirrorResult? _bestMatch(List<MirrorResult> results, String query) {
    if (results.isEmpty) return null;

    MirrorResult? best;
    var bestScore = 0.0;
    for (final result in results) {
      final score = _titleSimilarity(result.title, query);
      if (score > bestScore) {
        bestScore = score;
        best = result;
      }
    }
    if (best != null && bestScore >= 0.55) return best;
    // Only accept an ambiguous hit when the search returned a single candidate.
    return results.length == 1 ? results.first : null;
  }

  // ── Helpers ─────────────────────────────────────────────────────────────────

  String _searchQuery(String title) => searchTitleFrom(title);

  /// Rewrites the CDN master-playlist host to its premium edge.
  ///
  /// Measured against a live signed URL: `master.c.scdns.io` answered `200` in
  /// ~0.9 s average and `master-premium.c.scdns.io` answered `200` with the same
  /// three variants (2 672 748 / 1 341 596 / 287 375 bps) in ~0.7 s. The
  /// signature does not cover the host, so the same URL works on both.
  ///
  /// Scope, stated plainly: only the master playlist (~1 KB) moves. The video
  /// segments are served from a separate `r467--<id>.c.scdns.io` host that has
  /// no premium variant (`…-premium…` does not resolve), so this does not change
  /// how fast the media itself downloads.
  static String withPremiumHost(String url) {
    if (url.isEmpty) return url;
    const plain = '//master.c.scdns.io';
    const premium = '//master-premium.c.scdns.io';
    if (url.contains(premium) || !url.contains(plain)) return url;
    return url.replaceFirst(plain, premium);
  }

  String? _preferredStreamUrl(Map<String, String> qualities) {
    for (final entry in qualities.entries) {
      if ((entry.key.toLowerCase() == 'auto' || entry.key == 'تلقائي') &&
          entry.value.isNotEmpty) {
        return entry.value;
      }
    }

    var best = '';
    var bestHeight = -1;
    for (final entry in qualities.entries) {
      if (entry.value.isEmpty) continue;
      final height =
          int.tryParse(
            RegExp(r'(\d{3,4})').firstMatch(entry.key)?.group(1) ?? '',
          ) ??
          -1;
      if (height > bestHeight) {
        bestHeight = height;
        best = entry.value;
      }
    }
    if (best.isNotEmpty) return best;
    return qualities.values.isEmpty ? null : qualities.values.first;
  }

  String _absoluteUrl(String raw) {
    final value = _unescapeHtml(raw.trim());
    if (value.startsWith('http')) return value;
    if (value.startsWith('//')) return 'https:$value';
    return '$_base${value.startsWith('/') ? '' : '/'}$value';
  }

  String _cleanText(String raw) => _unescapeHtml(
    raw.replaceAll(RegExp(r'<[^>]*>|&nbsp;'), ' '),
  ).replaceAll(RegExp(r'\s{2,}'), ' ').trim();

  String _unescapeHtml(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&#8211;', '–')
      .replaceAll('&#039;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  /// Lightweight Arabic normalization for fuzzy title comparison.
  static String _normalize(String input) {
    var value = input.toLowerCase();
    value = value.replaceAll(RegExp('[\u0610-\u061A\u064B-\u065F\u0670]'), '');
    value = value
        .replaceAll(RegExp('[أإآٱ]'), 'ا')
        .replaceAll('ى', 'ي')
        .replaceAll('ة', 'ه')
        .replaceAll('ؤ', 'و')
        .replaceAll('ئ', 'ي')
        .replaceAll(RegExp(r'[^\w\s\u0600-\u06FF]'), ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ');
    return value.trim();
  }

  static double _titleSimilarity(String a, String b) {
    final left = _normalize(a);
    final right = _normalize(b);
    if (left.isEmpty || right.isEmpty) return 0;
    if (left == right) return 1.0;
    if (left.contains(right) || right.contains(left)) return 0.9;

    final leftTokens = left.split(' ').where((t) => t.length > 1).toSet();
    final rightTokens = right.split(' ').where((t) => t.length > 1).toSet();
    if (leftTokens.isEmpty || rightTokens.isEmpty) return 0;
    final overlap = leftTokens.intersection(rightTokens).length;
    final union = leftTokens.union(rightTokens).length;
    return union == 0 ? 0 : overlap / union;
  }

  static final Map<String, int> _arabicOrdinals = {
    'الاول': 1, 'الأول': 1, 'اول': 1, 'أول': 1,
    'الثاني': 2, 'الثانى': 2, 'ثاني': 2,
    'الثالث': 3, 'ثالث': 3,
    'الرابع': 4, 'رابع': 4,
    'الخامس': 5, 'خامس': 5,
    'السادس': 6, 'سادس': 6,
    'السابع': 7, 'سابع': 7,
    'الثامن': 8, 'ثامن': 8,
    'التاسع': 9, 'تاسع': 9,
    'العاشر': 10, 'عاشر': 10,
    'الحادي عشر': 11, 'الثاني عشر': 12, 'الثالث عشر': 13,
    'الرابع عشر': 14, 'الخامس عشر': 15, 'السادس عشر': 16,
    'السابع عشر': 17, 'الثامن عشر': 18, 'التاسع عشر': 19,
    'العشرون': 20, 'العشرين': 20,
  };

  static int? _arabicNumber(String? raw) {
    if (raw == null) return null;
    final value = raw.trim();
    if (value.isEmpty) return null;

    final direct = int.tryParse(value);
    if (direct != null) return direct;

    // Arabic-Indic digits (٠١٢٣٤٥٦٧٨٩) → Western digits.
    final western = value
        .split('')
        .map((char) {
          final code = char.codeUnitAt(0);
          if (code >= 0x0660 && code <= 0x0669) {
            return String.fromCharCode(code - 0x0660 + 0x30);
          }
          return char;
        })
        .join();
    final parsed = int.tryParse(western);
    if (parsed != null) return parsed;

    final key = value.replaceAll(RegExp(r'[^\u0621-\u064A\s]'), '').trim();
    return _arabicOrdinals[key] ?? _arabicOrdinals[key.replaceAll('ال', '')];
  }
}

class _MirrorContext {
  final String seriesTitle;
  final bool isSeries;
  final int? seasonNumber;
  final int? episodeNumber;

  const _MirrorContext({
    required this.seriesTitle,
    required this.isSeries,
    required this.seasonNumber,
    required this.episodeNumber,
  });
}
