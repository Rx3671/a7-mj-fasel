import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/core/models/watch_data.dart';
import 'package:fasel_plus/core/utils/html_parser.dart';
import 'package:fasel_plus/core/utils/app_logger.dart';
import 'package:fasel_plus/core/utils/api_cache.dart';
import 'package:fasel_plus/core/utils/title_search.dart';
import 'package:fasel_plus/core/utils/bounded_cache.dart';
import 'package:fasel_plus/services/hidden_webview/hidden_webview_bridge.dart';
import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/services/fasel_http.dart';
import 'package:fasel_plus/services/mirror_quality_extractor.dart';
import 'package:fasel_plus/services/network_client.dart';
import 'package:fasel_plus/services/mirror_index_cache.dart';
import 'package:fasel_plus/services/mirror_http_policy.dart';
import 'package:fasel_plus/services/mirror_mint_registry.dart';
import 'package:fasel_plus/services/mirror_search_page_adapter.dart';
import 'package:fasel_plus/services/mirror_search_pipeline.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:html/dom.dart' as html_dom;
import 'package:html/parser.dart' as html_parser;
import 'package:shared_preferences/shared_preferences.dart';

/// One card from the mirror's search results (`div.postDiv`).
class MirrorResult {
  final String url;
  final String title;

  /// `null` when the catalogue card carries no type label at all (anime cards
  /// often show only "انمي"). Exact-title matching decides then; the label wins
  /// when it exists.
  final bool? isSeries;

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
  final int? viewCount;

  const MirrorSeasonLink({
    required this.url,
    required this.label,
    this.number,
    this.viewCount,
  });
}

typedef _MirrorPlayback = ({
  Map<String, String> qualities,
  String contentPage,
  String playerPage,
});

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
/// Concurrent requests share the active resolution. Completed playlists expire with the playback.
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
    _lastFailure = _lastFailure.isEmpty ? reason : '$_lastFailure $reason';
  }

  static const String _primarySeed = String.fromEnvironment(
    'MIRROR_SEED',
    defaultValue: 'https://www.faselhd.cc',
  );
  static const String _secondarySeed = 'https://fasel-hd.co';
  String _base = _primarySeed;
  bool _discoveryDone = false;
  Future<bool>? _discovery;
  late final Future<void> _legacyCleanup = _removeLegacyLinks();

  Future<void> _removeLegacyLinks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('playback_quality_cache');
    } catch (error) {
      AppLogger.debug('Mirror', 'Could not remove old playback links: $error');
    }
  }

  late final Future<String?> _remoteBase = _loadRemoteBase();

  /// Base URL of the mirror renderer (exposed for diagnostics/tests).
  String get baseUrl => _base;

  /// Starts source discovery during application startup. The same in-flight
  /// discovery is shared with the first scrape/playback request.
  Future<bool> initializeSourceOrigin() async {
    await _legacyCleanup;
    final cached = await _loadCachedBase();
    if (cached != null) _base = cached;
    return _discover(firstSeed: cached);
  }

  Future<String?> _loadCachedBase() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('mirror_resolved_base')?.trim();
      if (raw == null || raw.isEmpty) return null;
      final uri = Uri.tryParse(raw);
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment ||
          uri.path.isNotEmpty && uri.path != '/') {
        return null;
      }
      return uri.origin;
    } catch (_) {
      return null;
    }
  }

  /// Hosts that belong to the gateway, not to the content library.
  static bool _isGatewayHost(String url) =>
      isFaselGateway(Uri.tryParse(url)?.host ?? '');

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

  final BoundedCache<String, MirrorSearchPage<MirrorResult>> _searchCache =
      BoundedCache(maxSize: 60);
  // Player tokens are single-use: a cached pair is refused on the second open
  // (`Token Expired!`). They are therefore minted per resolution and never
  // cached; the disk index still saves the expensive search/season hops.
  final MirrorMintRegistry _mintRegistry = MirrorMintRegistry();

  /// How long to stop calling the mirror after a bot-check challenge.
  static const Duration _challengeCooldown = Duration(minutes: 10);

  /// A host that answered `301` was retired, so every URL of it still in the
  /// caches (search results, episode pages, player tokens) is now a dead end.
  static const Duration _retireCooldown = Duration(hours: 1);
  static const int _retiredHostLimit = 20;

  /// Host that last answered like a challenge with the clear challenge page.
  ///
  /// Only this host is subject to the cooldown: a challenge on the gateway
  /// says nothing about the content host it redirects to, and cooling down
  /// globally sent every later resolution down the slow WebView path for ten
  /// minutes even though the content host answered `200` (measured).
  String? _challengedHost;
  DateTime? _challengeUntil;

  /// Hosts that answered `301`: their pages are retired, only their bare root is
  /// worth calling, because that is all they still redirect from (`web113018x`
  /// answered `301` to the root and to a query, measured).
  final Map<String, DateTime> _retiredHosts = {};

  static const Map<String, String> _redirectOnly = {
    'redirect': '0',
    'followRedirects': 'false',
  };

  bool _isRetired(String host) {
    final until = _retiredHosts[host.toLowerCase()];
    if (until == null) return false;
    if (DateTime.now().isBefore(until)) return true;
    _retiredHosts.remove(host.toLowerCase());
    return false;
  }

  List<String> get _retiredSeedHosts => _retiredHosts.keys
      .map((host) => Uri.parse(_base).replace(host: host).toString())
      .toList();

  void _retire() {
    final host = Uri.tryParse(_base)?.host.toLowerCase();
    if (host == null) return;
    _retiredHosts[host] = DateTime.now().add(_retireCooldown);
    if (_retiredHosts.length > _retiredHostLimit) {
      _retiredHosts.remove(_retiredHosts.keys.first);
    }
    _searchCache.clear();
  }

  bool get _isCoolingDown {
    final until = _challengeUntil;
    if (until == null) return false;
    final host = Uri.tryParse(_base)?.host;
    // The host was replaced (another host, or retired outright): the challenge
    // was recorded on the old one and says nothing about this client's next call.
    if (host != null && (_challengedHost != host || _isRetired(host))) {
      _challengeUntil = null;
      _challengedHost = null;
      return false;
    }
    if (DateTime.now().isBefore(until)) return true;
    _challengeUntil = null;
    _challengedHost = null;
    // Cooldown over: the host has probably rotated meanwhile, so pick the
    // current one again before the next attempt.
    _discoveryDone = false;
    unawaited(_discover());
    return false;
  }

  void _startCooldown(int status, String body) {
    final challenge = status == 200
        ? mirrorChallengePage(200, body)
        : _looksLikeChallenge(status, body);
    if (!challenge) return;
    // The gateway answers `403` with exactly this document for *any* request
    // carrying a query while only its bare root redirects — so the gateway is
    // not the thing that is challenged, and cooling it down would skip the
    // search hop that works. The clear page is what matters.
    if (_isGatewayHost(_base) &&
        body.contains('<title>Just a moment...</title>')) {
      return;
    }
    final host = Uri.tryParse(_base)?.host;
    if (host == null) return;
    _challengedHost = host;
    _challengeUntil = DateTime.now().add(_challengeCooldown);
  }

  final Map<String, Future<_MirrorPlayback?>> _inFlight = {};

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

      final playback = await _resolvePlayback(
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
      if (playback == null) {
        AppLogger.info(
          'Mirror',
          'No mirror stream for "${context.seriesTitle}" '
              '(season=${context.seasonNumber} episode=${context.episodeNumber}) '
              'in ${stopwatch.elapsedMilliseconds}ms — keeping faselplus stream',
        );
        return data;
      }

      // Preserve the signed URLs exactly as the player page supplied them.
      final qualities = playback.qualities;
      final preferred = _preferredStreamUrl(qualities);
      AppLogger.info(
        'Mirror',
        'Resolved ${qualities.length} qualities for "${context.seriesTitle}" '
            'in ${stopwatch.elapsedMilliseconds}ms → ${preferred?.split('/').last}',
      );

      String? nextEpisodeUrl;
      if (context.isSeries && !data.hasNextEpisode) {
        final page = await MirrorIndexCache.instance.contentPage(
          _contentKey(_searchQuery(context.seriesTitle), true),
        );
        if (page != null) {
          final episodes = await MirrorIndexCache.instance.episodes(
            page,
            context.seasonNumber!,
          );
          if (episodes != null) {
            nextEpisodeUrl = _pickEpisodeUrl(
              episodes,
              (context.episodeNumber!) + 1,
            );
          }
        }
      }
      return data.copyWith(
        streamUrl: preferred,
        qualities: qualities,
        streamReferer: playback.playerPage,
        nextEpisodeUrl: nextEpisodeUrl,
        autoplayEnabled: nextEpisodeUrl == null ? null : false,
      );
    } catch (e, stack) {
      AppLogger.error('Mirror', 'Mirror resolution failed', e, stack);
      return data;
    }
  }

  /// Solves the Cloudflare challenge in the hidden WebView and adopts the
  /// clearance of the *same* rendered document.
  ///
  /// Cookie and User-Agent are bound to each other: harvesting them with two
  /// separate navigations mixed one page's clearance with another page's
  /// identity, so the HTTP path kept being refused. [HiddenWebViewBridge
  /// .grabDocument] returns both (plus the final URL and the rendered HTML)
  /// under one navigation lock, and that document must really be the final
  /// content host — a gateway redirect or its wait page proves nothing.
  Future<bool> _recoverFromChallenge() async {
    final bridge = HiddenWebViewBridge.instance;
    if (!HiddenWebViewBridge.isSupported) {
      _fail('webview:unsupported');
      return false;
    }
    final stopwatch = Stopwatch()..start();
    try {
      final document = await bridge
          .grabDocument(
            '$_base/',
            referer: '$_base/',
            includeCookies: true,
            requireContentHost: true,
          )
          .timeout(const Duration(seconds: 20), onTimeout: () => null);
      if (document == null) {
        _fail('webview:challenge-unresolved');
        return false;
      }
      if (!mirrorContentDocumentReady(document.url, document.html)) {
        _fail('webview:content-host-unconfirmed');
        AppLogger.warning(
          'Mirror',
          'Rendered recovery document is not the content host '
              '(${document.url.host})',
        );
        return false;
      }
      if (document.cookie.trim().isEmpty) {
        _fail('webview:no-cookie');
        return false;
      }
      // Adopt the host the browser landed on, not the seed that redirected.
      if (document.url.host.isNotEmpty &&
          document.url.host != Uri.tryParse(_base)?.host) {
        _base = document.url.origin;
        _discoveryDone = true;
      }
      useBrowserSession(cookie: document.cookie, userAgent: document.userAgent);
      await _persistClearance(document.cookie);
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
    final previousAgent = _userAgentOverride;
    if (normalizedAgent != null && normalizedAgent.isNotEmpty) {
      _userAgentOverride = normalizedAgent;
    }
    _overridesLoaded = true;
    _challengeUntil = null;
    _searchCache.clear();
    // Compare against the value from *before* this assignment; the earlier
    // check compared it with itself and never persisted.
    if (normalizedAgent != null &&
        normalizedAgent.isNotEmpty &&
        normalizedAgent != previousAgent) {
      unawaited(_persistSession(agent: normalizedAgent));
    }
    AppLogger.info('Mirror', 'Browser session accepted, HTTP path re-enabled');
  }

  Future<void> _persistSession({required String agent}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('mirror_ua', agent);
    } catch (e) {
      AppLogger.warning('Mirror', 'Could not persist session agent: $e');
    }
  }

  /// True while the host is rate-limiting/challenging this client.
  bool get isCoolingDown => _isCoolingDown;

  /// Player document that minted the most recent signature.
  ///
  /// Kept as a legacy process-wide view; context and download references are
  /// stored per title/episode and exact stream URL in [_mintRegistry].
  String? _lastMintPage;

  /// Identity headers the native player must send for a stream it opens.
  ///
  /// The signed URL is bound to this client: the signature carries the IP and
  /// expires six hours after minting (`403` the moment the IP differs, measured).
  /// The player therefore has to look like the client the link was minted for —
  /// same playback User-Agent, same session cookie, and the minting page as
  /// Referer. AVPlayer's own identity (`AppleCoreMedia/…`, no Referer, no
  /// cookie) is what produced `-12660 / HTTP 403`.
  Future<Map<String, String>> streamRequestHeaders(
    Uri page, {
    String? referer,
  }) async {
    await _loadSessionOverrides();
    return faselMediaHeaders(
      _userAgent.isNotEmpty ? _userAgent : BaseService.userAgent,
      page,
      referer: referer,
      cookie: _cookie,
    );
  }

  /// Player page that minted the most recent signature, or null.
  ///
  /// Used by callers that only hold the URL (a saved download): the page is the
  /// only valid Referer for a link minted on it.
  String? get lastMintPage => _lastMintPage;

  Future<String?> mintPageFor(String streamUrl) async =>
      _mintRegistry.playerPageFor(streamUrl);

  /// Mints an unused player-token page for the source-player fallback.
  ///
  /// The `streamReferer` retained with a resolved stream is the page that was
  /// already fetched to extract qualities. Player tokens are single-use, so a
  /// fallback must re-open the associated content page, mint a fresh token, and
  /// send that content page as the player document's Referer.
  Future<MirrorMintReference?> freshSourcePlayerPageForFallback({
    required WatchPageData data,
    bool? isSeriesHint,
    String? seriesTitleHint,
    String? subtitleHint,
    String? watchUrlHint,
    int? seasonHint,
    int? episodeHint,
  }) async {
    final context = _contextFrom(
      data,
      isSeriesHint,
      seriesTitleHint,
      subtitleHint,
      watchUrlHint: watchUrlHint,
      seasonHint: seasonHint,
      episodeHint: episodeHint,
    );
    if (context == null) return null;

    final contextKey = _mintContextKey(
      context.seriesTitle,
      context.isSeries,
      context.seasonNumber,
      context.episodeNumber,
    );
    try {
      // _playerTokens cache-busts the content page by default so the mirror
      // issues a fresh token pair instead of returning the consumed one.
      final fresh = await _mintRegistry
          .freshPlayerPageForFallback(
            contextKey: contextKey,
            previouslyUsedPlayerPage: data.streamReferer,
            loadPlayerTokens: _playerTokens,
            maxPlayerServers: _maxPlayerServers,
          )
          .timeout(const Duration(seconds: 15), onTimeout: () => null);
      if (fresh == null) {
        AppLogger.warning(
          'Mirror',
          'No fresh player token for source fallback',
        );
      }
      return fresh;
    } catch (error) {
      AppLogger.warning(
        'Mirror',
        'Fresh source-player token request failed (${error.runtimeType})',
      );
      return null;
    }
  }

  /// Scrapes season view counts from the mirror's series overview cards.
  ///
  /// Counts are keyed by explicit season number, never card order, because the
  /// site often renders newest seasons first. Returns an empty map on a mirror
  /// challenge or unavailable page; the caller can keep the catalogue UI intact.
  Future<Map<int, int>> fetchSeasonViewCounts(String title) async {
    if (title.trim().isEmpty || _isCoolingDown) return const {};
    try {
      final remote = await _remoteBase;
      final automatic = remote == null || _isGatewayHost(remote);
      if (!automatic) {
        _base = remote;
      } else if (!_discoveryDone && !await _discover(firstSeed: remote)) {
        return const {};
      }

      final result = await _findContentPage(
        _searchQuery(title),
        isSeries: true,
        fetchPage: (term, page) => _search(term, page: page),
      );
      final seriesUrl = result.match?.url;
      if (seriesUrl == null || seriesUrl.isEmpty) return const {};

      final html = await _fetchHtml(seriesUrl, referer: '$_base/');
      if (html == null) return const {};
      final counts = <int, int>{};
      for (final season in _parseSeasonLinks(html)) {
        final number = season.number;
        final count = season.viewCount;
        if (number != null && number > 0 && count != null) {
          counts[number] = count;
        }
      }
      return Map.unmodifiable(counts);
    } catch (error) {
      AppLogger.warning(
        'Mirror',
        'Season view-count scrape failed (${error.runtimeType})',
      );
      return const {};
    }
  }

  Future<Map<String, String>?> resolveQualities({
    required String title,
    required bool isSeries,
    int? seasonNumber,
    int? episodeNumber,
  }) async {
    final playback = await _resolvePlayback(
      title: title,
      isSeries: isSeries,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
    );
    return playback?.qualities;
  }

  /// Legacy compatibility helper for callers that explicitly need a premium
  /// host URL. Stream resolution preserves the mirror's supplied URL unchanged.
  static String premiumUrl(String url) =>
      url.replaceFirst('//master.c.scdns.io/', '//master-premium.c.scdns.io/');

  /// Internal quality entry that carries the official `master` URL as the
  /// fallback when the premium edge refuses the signed link. Keys starting with
  /// `_` are never shown in the player's quality menu.
  static const String officialMasterKey = '_official_master';

  /// Swaps only the `auto`/master host to the premium edge, inside extraction.
  ///
  /// The premium host answers the same signed path (`200`, verified), and the
  /// official master is kept next to it so the player can fall back without any
  /// rewriting at playback time.
  static Map<String, String> withPremiumMaster(Map<String, String> qualities) {
    MapEntry<String, String>? autoEntry;
    for (final entry in qualities.entries) {
      final key = entry.key.toLowerCase();
      if (key == 'auto' || entry.key == 'تلقائي') {
        autoEntry = entry;
        break;
      }
    }
    if (autoEntry == null) return qualities;
    final original = autoEntry.value;
    if (original.isEmpty || !original.contains('.m3u8')) return qualities;
    final premium = premiumUrl(original);
    if (premium == original) return qualities;

    final result = <String, String>{};
    for (final entry in qualities.entries) {
      if (entry.key == officialMasterKey) continue;
      if (entry.key == autoEntry.key) {
        result[entry.key] = premium;
        result[officialMasterKey] = original;
      } else {
        result[entry.key] = entry.value;
      }
    }
    return result;
  }

  /// Fresh signature for the same item, without repeating the search chain.
  ///
  /// A refused stream (`403`, `CoreMediaErrorDomain -12660`) is a link from an
  /// earlier resolution: bound to another IP or older than six hours. Every
  /// token issued on the episode page is usually still valid, and the page
  /// shapes the URLs to *this* client — so the page is asked again and its
  /// player page minted, instead of resolving an episode page that an index
  /// entry may still hand back unchanged.
  Future<Map<String, String>?> renewQualities({
    required String title,
    String? subtitle,
    required bool isSeries,
    String? watchUrlHint,
    int? seasonHint,
    int? episodeHint,
  }) async {
    final context = _contextFrom(
      WatchPageData(title: title, subtitle: subtitle),
      isSeries,
      title,
      subtitle,
      watchUrlHint: watchUrlHint,
      seasonHint: seasonHint,
      episodeHint: episodeHint,
    );
    if (context == null) return null;

    // The player URL belongs to a specific resolution context, but it is not
    // the document that can mint a replacement token. Re-open the original
    // movie/episode document associated with this exact title/episode instead.
    final contextKey = _mintContextKey(
      context.seriesTitle,
      context.isSeries,
      context.seasonNumber,
      context.episodeNumber,
    );
    final renewed = await _mintRegistry.renew(
      contextKey: contextKey,
      loadPlayerTokens: (contentPage) => _playerTokens(contentPage),
      loadHttpQualities: _mintLegacyToken,
      loadWebViewQualities: _mintInWebView,
      maxPlayerServers: _maxPlayerServers,
    );
    if (renewed == null) {
      _fail('renew:no-fresh-player');
      return null;
    }

    final qualities = withPremiumMaster(renewed.qualities);
    _lastMintPage = renewed.playerPage;
    AppLogger.info(
      'Mirror',
      'Re-minted ${qualities.length} qualities on '
          '${Uri.parse(renewed.contentPage).path}',
    );
    return qualities;
  }

  /// The plain-HTTP half of a re-mint. Empty on any refusal.
  Future<Map<String, String>> _mintLegacyToken(
    String token,
    String pageUrl,
  ) async {
    final html = await _get(playerUrl: token, referer: pageUrl);
    if (html == null) return const {};
    // A stale token cannot be retried into validity: the registry moves to the
    // next player document (and its fresh tokens) instead of delaying here.
    if (looksLikeExpiredTokenPage(html) || looksLikeWaitPage(html)) {
      return const {};
    }
    return _parseQualitiesOffThread(html);
  }

  Future<Map<String, String>?> _mintInWebView(String token) async {
    if (!HiddenWebViewBridge.isSupported) return null;
    try {
      final buttons = await HiddenWebViewBridge.instance.grabQualityButtons(
        token,
      );
      return buttons == null || buttons.isEmpty ? null : buttons;
    } catch (error) {
      AppLogger.warning(
        'Mirror',
        'Re-mint through the renderer failed: $error',
      );
      return null;
    }
  }

  Future<_MirrorPlayback?> _resolvePlayback({
    required String title,
    required bool isSeries,
    int? seasonNumber,
    int? episodeNumber,
  }) {
    final query = _searchQuery(title);
    if (query.isEmpty) return Future.value(null);
    if (isSeries &&
        (seasonNumber == null ||
            seasonNumber < 1 ||
            episodeNumber == null ||
            episodeNumber < 1)) {
      _fail('context:missing-episode-markers');
      return Future.value(null);
    }

    final cacheKey = [
      isSeries ? 's' : 'm',
      _normalize(title),
      isSeries ? (seasonNumber!) : 0,
      isSeries ? (episodeNumber!) : 0,
    ].join('|');

    final pending = _inFlight[cacheKey];
    if (pending != null) return pending;

    final future =
        _resolveUncached(
          query: query,
          isSeries: isSeries,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
        ).whenComplete(() {
          _inFlight.remove(cacheKey);
        });

    _inFlight[cacheKey] = future;
    return future;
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
    final preferred = _preferredStreamUrl(qualities);
    return preferred;
  }

  /// Returns zero for an unnumbered label; an index is not a season ordinal.
  static int seasonNumberForLabel(String label, int index) {
    final markedSeason = parseEpisodeMarkers(label).season;
    if (markedSeason != null) return markedSeason;
    final ordinal = _ordinalNumber(label);
    if (ordinal != null) return ordinal;
    final digits = RegExp(r'[0-9٠-٩۰-۹]+').firstMatch(label)?.group(0);
    return _arabicNumber(digits) ??
        _arabicNumber(label.split(RegExp(r'[\s\-–—_.:]+')).last) ??
        0;
  }

  /// Numbers of an Arabic ordinal label in the order they are written.
  ///
  /// `الموسم الحادي عشر` means season 11, but reading whole tokens left eleven
  /// numbers; in RTL text the unit follows the ten directly (`الحادي`=`1`,
  /// `عشر`=`10`), so the pair reads as 1 then 10 and combines to 11. A bare
  /// `موسم 6` is read the same way. Null when the label holds no number.
  static List<int>? rtlLabelOrder(String label) {
    var text = label;
    final prefix = RegExp(
      r'^(?:الموسم|موسم|season)\s+',
      caseSensitive: false,
    ).firstMatch(text);
    if (prefix != null) text = text.substring(prefix.end);
    final numbers = <int>[];
    for (final token in text.split(RegExp(r'[\s\-–_]+'))) {
      if (token.isEmpty) continue;
      final digits = RegExp(r'^[0-9٠-٩۰-۹]+$').hasMatch(token)
          ? _arabicNumber(token)
          : null;
      if (digits != null) {
        numbers.add(digits);
        continue;
      }
      final ordinal = ordinalNumbers[token];
      if (ordinal == null) continue;
      // The unit is written before its ten; the 1..10 after a ten is the one.
      final previous = numbers.isEmpty ? 0 : numbers.last;
      numbers.add(
        previous >= 10 && previous <= 90 && ordinal <= 10
            ? previous ~/ 10
            : ordinal,
      );
    }
    return numbers.isEmpty ? null : numbers;
  }

  /// Arabic ordinals, masculine and feminine, as written inside the season
  /// labels (`الموسم السادس`, `الحلقة الأولـى`).
  static const Map<String, int> ordinalNumbers = {
    'الأول': 1,
    'الأولـى': 1,
    'الاولى': 1,
    'الحادي': 1,
    'الحادية': 1,
    'الحادى': 1,
    'الثاني': 2,
    'الثانية': 2,
    'الثانى': 2,
    'الثالث': 3,
    'الثالثة': 3,
    'الرابع': 4,
    'الرابعة': 4,
    'الخامس': 5,
    'الخامسة': 5,
    'السادس': 6,
    'السادسة': 6,
    'السابع': 7,
    'السابعة': 7,
    'الثامن': 8,
    'الثامنة': 8,
    'التاسع': 9,
    'التاسعة': 9,
    'العاشر': 10,
    'العاشرة': 10,
    'عشر': 11,
    'عشرة': 11,
    'عشرون': 20,
    'عشرين': 20,
    'العشرون': 20,
    'ثلاثون': 30,
    'ثلاثين': 30,
    'الثلاثون': 30,
    'اربعون': 40,
    'أربعون': 40,
    'اربعين': 40,
    'أربعين': 40,
    'خمسون': 50,
    'خمسين': 50,
    'الخمسون': 50,
    'ستون': 60,
    'ستين': 60,
    'الستون': 60,
    'سبعون': 70,
    'سبعين': 70,
    'السبعون': 70,
    'ثمانون': 80,
    'ثمانين': 80,
    'الثمانون': 80,
    'تسعون': 90,
    'تسعين': 90,
    'التسعون': 90,
  };

  /// Decodes a URL for label matching without letting malformed percent
  /// escapes from provider pages break a widget build or playback route.
  static String decodeUrlSafely(String value) {
    try {
      return Uri.decodeFull(value);
    } catch (_) {
      return value;
    }
  }

  /// Parses the season/episode numbers out of an Arabic watch-page title.
  ///
  /// Handles `الموسم الاول – الحلقة 3`, `الموسم 2 - الحلقة 12`, and bare
  /// `الحلقة 5` (season assumed to be [defaultSeason]).
  static ({int? season, int? episode}) parseEpisodeMarkers(
    String text, {
    int? defaultSeason,
  }) {
    const separator = r'[\s\-–—_.:]*';
    final seasonMatch = RegExp(
      '(?:الموسم|موسم|season)$separator(.+?)(?=$separator(?:الحلقة|episode)|\$)',
      caseSensitive: false,
    ).firstMatch(text);
    final episodeMatch = RegExp(
      '(?:الحلقة|episode)$separator(.+?)(?=$separator(?:الموسم|season)|\$)',
      caseSensitive: false,
    ).firstMatch(text);
    final compactMatch = RegExp(
      r'\bs\s*([0-9٠-٩۰-۹]{1,2})\s*e\s*([0-9٠-٩۰-۹]{1,3})\b',
      caseSensitive: false,
    ).firstMatch(text);

    int? markerNumber(RegExpMatch? match) {
      final value = match?.group(1)?.trim();
      if (value == null || value.isEmpty) return null;
      return _arabicNumber(value) ?? _ordinalNumber(value);
    }

    return (
      season:
          markerNumber(seasonMatch) ??
          _arabicNumber(compactMatch?.group(1) ?? '') ??
          defaultSeason,
      episode:
          markerNumber(episodeMatch) ??
          _arabicNumber(compactMatch?.group(2) ?? ''),
    );
  }

  /// Strips season/episode/quality noise so the mirror search matches the show.
  static String searchTitleFrom(String text) {
    var value = text;
    value = value.replaceAll(RegExp(r'\s*(?:الموسم|موسم)\s+[^\s\-–]+.*$'), '');
    value = value.replaceAll(RegExp(r'\s*(?:الحلقة|حلقة)\s+[^\s\-–]+.*$'), '');
    // The mirror labels some seasons/episodes in English too:
    // "X - Season 2 - Episode 5", "X 2nd Season", "X S02E05".
    value = value.replaceAll(
      RegExp(r'\s*\bseason\s*\d+\b.*$', caseSensitive: false),
      '',
    );
    value = value.replaceAll(
      RegExp(
        r'\s*\b\d{1,2}(?:st|nd|rd|th)\s+season\b.*$',
        caseSensitive: false,
      ),
      '',
    );
    value = value.replaceAll(
      RegExp(
        r'\s*\b(?:second|third|fourth|fifth)\s+season\b.*$',
        caseSensitive: false,
      ),
      '',
    );
    value = value.replaceAll(
      RegExp(r'\s*\bs\s*\d{1,2}\s*e\s*\d{1,3}\b.*$', caseSensitive: false),
      '',
    );
    // "الجزء الثاني" and "Part 2" are the same marker; translate instead of
    // dropping so the number stays available to the matcher.
    value = value.replaceFirstMapped(RegExp(r'\s*الجزء\s+(\S+)'), (match) {
      final number = _arabicNumber(match.group(1));
      return number == null ? match.group(0)! : ' part $number';
    });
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

  /// Title as the UI should show it: no type prefix and no season/episode or
  /// quality markers ("X - الموسم 2 الحلقة 9" → "X").
  ///
  /// The mirror's weekly cards and product pages put the markers inside the
  /// title itself; the loading screen and the player header showed that raw
  /// text even though the episode line already carries the numbers.
  static String displayTitle(String text) {
    var value = _stripTypePrefix(searchTitleFrom(text));
    value = value.replaceAll(RegExp(r'[\s\-–—:•|,]+$'), '').trim();
    return value.isEmpty ? text.trim() : value;
  }

  // ── Resolution steps ────────────────────────────────────────────────────────

  Future<bool> _discover({String? firstSeed}) => _discovery ??= _resolveSeed(
    firstSeed: firstSeed,
  ).whenComplete(() => _discovery = null);

  Future<_MirrorPlayback?> _resolveUncached({
    required String query,
    required bool isSeries,
    int? seasonNumber,
    int? episodeNumber,
  }) async {
    _lastFailure = '';
    final coolingDown = _isCoolingDown;
    await _legacyCleanup;
    final remote = await _remoteBase;
    final automatic = remote == null || _isGatewayHost(remote);
    if (!automatic) {
      _base = remote;
    } else if (!_discoveryDone && !await _discover(firstSeed: remote)) {
      _fail('gateway:no-destination');
      return null;
    }
    if (coolingDown) {
      _fail('cooldown');
      // A challenge is exactly why we are cooling down, and the hidden WebView is
      // the one client that can clear it. Harvest its clearance cookie and hand
      // it to the HTTP path — otherwise the cooldown can never end and every play
      // fails with "no stream links" for the rest of the session.
      final recovered = await _recoverFromChallenge();
      if (recovered) {
        _lastFailure = '';
      } else if (automatic) {
        // A clearance harvested on the old host is worth nothing on the host
        // that answers now, and only the WebView would meet the old one — so
        // rotating before falling back is what lets the HTTP path work again.
        final previousBase = _base;
        if (await _discover(firstSeed: remote) &&
            _base != previousBase &&
            _challengeUntil != null) {
          _challengeUntil = null;
          _challengedHost = null;
          _lastFailure = '';
        }
      }
    }

    final contextKey = _mintContextKey(
      query,
      isSeries,
      seasonNumber,
      episodeNumber,
    );

    // Fast path: plain HTTP + the static deobfuscator.
    if (!_isCoolingDown) {
      var viaHttp = await _resolveViaHttp(
        query: query,
        isSeries: isSeries,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
      );
      // `_resolveViaHttp` may have started a cooldown mid-way (a real challenge
      // on the content host). Its second half runs on the WebView, which is the
      // one client that answers a challenge — not worth repeating the HTTP hops
      // here before handing over.
      if (viaHttp != null) return _rememberPlayback(contextKey, viaHttp);

      // In automatic mode a failed lookup may mean the content host rotated.
      final previousBase = _base;
      if (automatic &&
          !_isCoolingDown &&
          await _discover(firstSeed: remote) &&
          _base != previousBase) {
        viaHttp = await _resolveViaHttp(
          query: query,
          isSeries: isSeries,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
        );
        if (viaHttp != null) return _rememberPlayback(contextKey, viaHttp);
      }
    }

    // Slow but challenge-proof path: render the pages in the hidden WebView,
    // which runs the real Cloudflare JS and hands back the injected buttons.
    final viaWebView = await _resolveViaWebView(
      query: query,
      isSeries: isSeries,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
    );
    return viaWebView == null
        ? null
        : _rememberPlayback(contextKey, viaWebView);
  }

  Future<_MirrorPlayback?> _resolveViaHttp({
    required String query,
    required bool isSeries,
    int? seasonNumber,
    int? episodeNumber,
  }) async {
    final searchResult = await _findContentPage(
      query,
      isSeries: isSeries,
      fetchPage: (term, page) => _search(term, page: page),
    );
    final pageUrl = searchResult.match?.url;
    if (searchResult.status != MirrorSearchStatus.matched || pageUrl == null) {
      _fail(switch (searchResult.status) {
        MirrorSearchStatus.challenge => 'http:challenge',
        MirrorSearchStatus.unavailable => 'http:search-unavailable',
        MirrorSearchStatus.invalidDom => 'http:search-invalid-dom',
        MirrorSearchStatus.noMatch => 'http:no-search-match',
        MirrorSearchStatus.matched => 'http:no-search-match',
      });
      AppLogger.warning(
        'Mirror',
        'Search ${searchResult.status.name} for '
            '${isSeries ? 'series' : 'movie'} "$query"',
      );
      return null;
    }

    final String? targetPageUrl;
    if (isSeries) {
      targetPageUrl = await _episodePageUrl(
        seriesUrl: pageUrl,
        seasonNumber: seasonNumber!,
        episodeNumber: episodeNumber!,
      );
    } else {
      targetPageUrl = pageUrl;
    }
    if (targetPageUrl == null) {
      AppLogger.warning(
        'Mirror',
        'No episode page for "$query" s$seasonNumber e$episodeNumber',
      );
      return null;
    }

    var tokens = await _playerTokens(targetPageUrl);
    if (tokens.isEmpty) {
      _fail('http:no-token');
      AppLogger.warning(
        'Mirror',
        'No player token on $targetPageUrl — page shape changed or blocked',
      );
      return null;
    }

    // Try every watch server on this document first: one token can be stale
    // while the next one still answers the real player.
    var playback = await _mintFromPlayerTokens(tokens, targetPageUrl);
    if (playback != null) return playback;

    // All tokens refused. They are re-issued by rendering the episode/movie
    // document itself, and a cache-busted request is what made the mirror mint
    // a different, valid pair (measured). One bounded refresh only.
    AppLogger.info(
      'Mirror',
      'Player tokens expired/refused; re-minting from the content page',
    );
    tokens = await _playerTokens(targetPageUrl);
    if (tokens.isEmpty) {
      _fail('http:no-fresh-token');
      return null;
    }
    playback = await _mintFromPlayerTokens(tokens, targetPageUrl);
    if (playback != null) return playback;
    _fail('http:tokens-refused');
    return null;
  }

  /// Player page(s) for [tokens] → qualities, skipping empty/wait/expired pages.
  Future<_MirrorPlayback?> _mintFromPlayerTokens(
    List<String> tokens,
    String contentPage,
  ) async {
    for (final token in tokens.take(_maxPlayerServers)) {
      final html = await _get(playerUrl: token, referer: contentPage);
      if (html == null) continue;
      if (looksLikeExpiredTokenPage(html)) {
        // Every token belongs to the same rendered document: once one is
        // expired, the rest are too. Return so the caller re-mints the page.
        AppLogger.info('Mirror', 'Expired player token; refreshing the page');
        return null;
      }
      if (looksLikeWaitPage(html)) {
        AppLogger.info(
          'Mirror',
          'Wait page on player page, trying next server',
        );
        continue;
      }
      final parsed = await _parseQualitiesOffThread(
        html,
        baseUrl: Uri.tryParse(token),
      );
      if (parsed.isNotEmpty) {
        return (qualities: parsed, contentPage: contentPage, playerPage: token);
      }
    }
    return null;
  }

  /// Deobfuscating a large player page is CPU-bound (hundreds of ms), so it runs
  /// on a worker isolate instead of the frame-producing one.
  Future<Map<String, String>> _parseQualitiesOffThread(
    String html, {
    Uri? baseUrl,
  }) async {
    if (kIsWeb) {
      return MirrorQualityExtractor.parse(html, baseUrl: baseUrl).qualities;
    }
    try {
      return await Isolate.run(
        () => MirrorQualityExtractor.parse(html, baseUrl: baseUrl).qualities,
      ).timeout(
        const Duration(seconds: 10),
        onTimeout: () => const <String, String>{},
      );
    } catch (error) {
      // Avoid retrying CPU-heavy deobfuscation synchronously on the UI isolate.
      AppLogger.warning('Mirror', 'Player extraction isolate failed: $error');
      return const <String, String>{};
    }
  }

  /// Same chain as [_resolveViaHttp], but every hop is rendered inside the
  /// hidden WebView so Cloudflare's JavaScript challenge is solved for us.
  ///
  /// The rendered player page already contains the injected
  /// `<button class="hd_btn" data-url="…">` markup, so the static
  /// deobfuscator is not needed on this path at all.
  Future<_MirrorPlayback?> _resolveViaWebView({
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
    try {
      // 0. Disk index first. Each rendered hop costs 1.5–4 s, so starting from
      //    a known episode URL removes up to three of them.
      String? targetPageUrl;
      // A slot filled by the HTTP path that then failed leaves its base on the
      // gateway; rendering `/video_player` on the gateway yields no buttons.
      // Adopt the content host first so every hop is fetched from one host.
      if (_isGatewayHost(_base)) await _discover();
      if (isSeries) {
        final pageUrl = await MirrorIndexCache.instance.contentPage(
          _contentKey(query, true),
        );
        if (pageUrl != null) {
          final indexed = await MirrorIndexCache.instance.episodes(
            pageUrl,
            seasonNumber!,
          );
          if (indexed != null) {
            targetPageUrl = _pickEpisodeUrl(indexed, episodeNumber!);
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
        final searchResult = await _findContentPage(
          query,
          isSeries: isSeries,
          fetchPage: (term, page) async {
            final searchUrl = searchPageUrl(_searchUrl(term), page);
            final documentResult = await bridge
                .grabDocumentResult(
                  searchUrl,
                  referer: '$_base/',
                  timeout: const Duration(seconds: 10),
                  requireContentHost: true,
                )
                .timeout(
                  const Duration(seconds: 12),
                  onTimeout: () => const HiddenWebViewDocumentResult(
                    status: HiddenWebViewFetchStatus.timeout,
                  ),
                );
            // Adopt the final HTTP(S) origin before resolving relative card URLs
            // and before the shared plan constructs the next pagination URL.
            final currentBase = Uri.parse('$_base/');
            final adoptedBase = mirrorSearchBaseAfterWebView(
              currentBase: currentBase,
              result: documentResult,
            );
            if (adoptedBase.origin != currentBase.origin) {
              AppLogger.info(
                'Mirror',
                'Rendered search landed on ${adoptedBase.origin}; adopting it',
              );
              _base = adoptedBase.origin;
              _searchCache.clear();
              _discoveryDone = true;
            }
            final pageResult = mirrorSearchPageFromWebViewResult(
              result: documentResult,
              base: Uri.parse('$_base/'),
              parse: parseSearchPage,
            );
            if (pageResult.status == MirrorSearchPageStatus.results) {
              _searchCache.put(_searchCacheKey(_base, term, page), pageResult);
            }
            return pageResult;
          },
        );
        final pageUrl = searchResult.match?.url;
        if (searchResult.status != MirrorSearchStatus.matched ||
            pageUrl == null) {
          _fail(switch (searchResult.status) {
            MirrorSearchStatus.challenge => 'webview:search-challenge',
            MirrorSearchStatus.unavailable => 'webview:search-unavailable',
            MirrorSearchStatus.invalidDom => 'webview:search-invalid-dom',
            MirrorSearchStatus.noMatch => 'webview:no-search-match',
            MirrorSearchStatus.matched => 'webview:no-search-match',
          });
          return null;
        }

        // 2. Series → season → episode page, or the movie page directly.
        targetPageUrl = pageUrl;
        if (isSeries) {
          final seriesHtml = await bridge.grabHtml(pageUrl, referer: '$_base/');
          if (seriesHtml == null) {
            _fail('webview:series-null');
            return null;
          }
          final seasons = _parseSeasonLinks(seriesHtml);
          var episodes = seasons.isNotEmpty
              ? const <MirrorEpisodeLink>[]
              : _parseEpisodeLinks(seriesHtml);
          if (episodes.isEmpty) {
            final season = _pickSeason(seasons, seasonNumber!);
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
              seasonNumber!,
              episodes,
            );
          }
          targetPageUrl = _pickEpisodeUrl(episodes, episodeNumber!);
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
      final tokens = await _renderedPlayerTokens(bridge, targetPageUrl);
      if (tokens.isEmpty) {
        _fail('webview:page-null');
        return null;
      }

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
        return (
          qualities: qualities,
          contentPage: targetPageUrl,
          playerPage: token,
        );
      }

      // Every token from this render was refused. A cache-busted render mints a
      // fresh pair (tokens are single-use), so retry once instead of failing.
      final fresh = await _renderedPlayerTokens(
        bridge,
        targetPageUrl,
        cacheBuster: true,
      );
      for (final token in fresh.take(_maxPlayerServers)) {
        final qualities = await bridge.grabQualityButtons(token);
        if (qualities == null || qualities.isEmpty) continue;
        return (
          qualities: qualities,
          contentPage: targetPageUrl,
          playerPage: token,
        );
      }
      _fail('webview:tokens-refused');
      return null;
    } catch (error, stack) {
      AppLogger.error(
        'Mirror',
        'WebView resolution failed for "$query"',
        error,
        stack,
      );
      return null;
    }
  }

  /// Renders the content page in the WebView and returns its player tokens.
  Future<List<String>> _renderedPlayerTokens(
    HiddenWebViewBridge bridge,
    String pageUrl, {
    bool cacheBuster = false,
  }) async {
    var requestUrl = pageUrl;
    if (cacheBuster) {
      final stamp = DateTime.now().microsecondsSinceEpoch;
      requestUrl = pageUrl.contains('?')
          ? '$pageUrl&_hwv=$stamp'
          : '$pageUrl?_hwv=$stamp';
    }
    final pageHtml = await bridge.grabHtml(requestUrl, referer: '$_base/');
    if (pageHtml == null) return const [];
    return _extractPlayerTokens(pageHtml);
  }

  /// The admin page's link, if one is published. Never throws.
  Future<String?> _loadRemoteBase() async {
    try {
      if (!await CloudAccount.instance.init().timeout(
        const Duration(seconds: 4),
      )) {
        return null;
      }
      final snap = await FirebaseFirestore.instance
          .collection('app')
          .doc('update')
          .get()
          .timeout(const Duration(seconds: 4));
      final raw = snap.data()?['mirrorUrl']?.toString().trim() ?? '';
      if (raw.isEmpty) return null;
      final uri = Uri.tryParse(raw);
      if (uri == null ||
          uri.host.isEmpty ||
          uri.scheme != 'https' ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment) {
        return null;
      }
      final path = uri.path == '/'
          ? ''
          : uri.path.replaceFirst(RegExp(r'/+$'), '');
      return '${uri.origin}$path';
    } catch (e) {
      AppLogger.debug('Mirror', 'Admin link unavailable: $e');
      return null;
    }
  }

  /// Finds the host that serves the library *now*.
  ///
  /// A retired host no longer hands out URLs, it only answers its own root with
  /// a `301` to the host that replaced it — so it is walked with its redirects
  /// followed. [firstSeed] (the admin link) wins when it works.
  Future<bool> _resolveSeed({String? firstSeed}) async {
    await _loadSessionOverrides();
    Future<FaselLanding> follow(
      String seed, {
      required bool followRedirects,
    }) async {
      try {
        final response = await _net
            .get(
              seed,
              isFullUrl: true,
              headers: {
                ..._documentHeaders(
                  accept: 'text/html,application/xhtml+xml;q=0.9,*/*;q=0.8',
                  includeCookie: false,
                ),
                if (!followRedirects) ..._redirectOnly,
              },
            )
            .timeout(const Duration(seconds: 15));
        return (status: response.statusCode, uri: Uri.tryParse(response.url));
      } catch (error) {
        AppLogger.debug('Mirror', 'Discovery from $seed failed: $error');
        return (status: 0, uri: null);
      }
    }

    final cached = await _loadCachedBase();
    final next =
        await resolveFaselDestination([
          ?firstSeed,
          ?cached,
          _primarySeed,
          _secondarySeed,
        ], (seed) => follow(seed, followRedirects: true)) ??
        await resolveFaselDestination(
          _retiredSeedHosts,
          (seed) => follow(seed, followRedirects: true),
        );
    if (next == null) return false;
    if (next != _base) {
      _searchCache.clear();
      _base = next;
    }
    if (next != cached) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('mirror_resolved_base', next);
      } catch (error) {
        AppLogger.warning('Mirror', 'Could not persist resolved base URL');
      }
    }
    _discoveryDone = true;
    return true;
  }

  String _searchUrl(String query) {
    final encoded = Uri.encodeQueryComponent(query);
    return '$_base/?s=$encoded';
  }

  /// Measured: the mirror prints 24 cards per search page.
  static const int _searchPageSize = 24;

  /// One extra page is enough for the titles the first page buries; anything
  /// deeper would cost more hops than the disk index saves.
  static const int _maxSearchPages = 2;

  /// Limit broad fallback variants in a single lookup while preserving both
  /// pages of the more specific queries. Disk-index hits skip this plan.
  static const int _maxSearchPagesTotal = 12;

  /// Search page URL for [page] (1-based). Page 2 uses `&paged=2`, which is the
  /// shape the mirror's own pagination links use.
  static String searchPageUrl(String searchUrl, int page) =>
      page <= 1 ? searchUrl : '$searchUrl&paged=$page';

  /// App title → the mirror's own card title, for localized anime whose English
  /// name is nowhere in the catalogue (a data fact, not a matching rule).
  static const Map<String, List<String>> _mirrorAliases = {
    'a returner s magic should be special': [
      'Kikansha no Mahou wa Tokubetsu desu',
    ],
    'the garden of sinners a study in murder part 2': [
      'Kara no Kyoukai 7 – Murder Speculation',
    ],
  };

  /// Public for tests: mirror titles that should also be searched for [title].
  static List<String> mirrorAliasQueries(String title) =>
      _mirrorAliases[_normalize(searchTitleFrom(title))] ?? const [];

  static Iterable<({String term, String target})> _searchAttempts(
    String title,
  ) sync* {
    for (final term in searchQueries(title)) {
      yield (term: term, target: title);
    }
    for (final alias in mirrorAliasQueries(title)) {
      yield (term: alias, target: alias);
    }
  }

  /// `/?s=<query>` → best matching page URL for the requested content type.
  ///
  /// The result is stored on disk: the search hop (~1 s) only answers "where is
  /// this title", and that answer is stable for [MirrorIndexCache.ttl].
  Future<MirrorSearchPlanResult<MirrorResult>> _findContentPage(
    String query, {
    required bool isSeries,
    required Future<MirrorSearchPage<MirrorResult>> Function(String, int)
    fetchPage,
  }) async {
    final indexKey = _contentKey(query, isSeries);
    final cachedPage = await MirrorIndexCache.instance.contentPage(indexKey);
    if (cachedPage != null) {
      return MirrorSearchPlanResult(
        status: MirrorSearchStatus.matched,
        match: MirrorResult(url: cachedPage, title: query, isSeries: isSeries),
        pagesFetched: 0,
        attemptsTried: 0,
      );
    }

    final result = await runMirrorSearchPlan<MirrorResult>(
      attempts: _searchAttempts(query),
      fetchPage: fetchPage,
      pageSize: _searchPageSize,
      maxPages: _maxSearchPages,
      maxPagesFetched: _maxSearchPagesTotal,
      selectMatch: (results, target) =>
          bestSearchMatch(results, target, isSeries: isSeries),
    );
    AppLogger.debug(
      'Mirror',
      'Search plan ${result.status.name}: ${result.pagesFetched} page(s), '
          '${result.attemptsTried} term(s)',
    );
    if (result.status == MirrorSearchStatus.matched && result.match != null) {
      await MirrorIndexCache.instance.putContentPage(
        _contentKey(query, isSeries),
        result.match!.url,
      );
    }
    return result;
  }

  String _contentKey(String query, bool isSeries) =>
      'v4|$_base|${isSeries ? 's' : 'm'}|$query';

  static String _stripTypePrefix(String query) {
    var value = query
        .replaceFirst(
          RegExp(
            r'^(?:مسلسل|فيلم|مسلسلة|برنامج|انمي|أنمي|movie|series|anime)\s+',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    // Weekly/latest cards append type labels, but "The Movie" and "The
    // Series" can be part of the title itself.
    if (!RegExp(
      r'\bthe\s+(?:movie|series|anime)$',
      caseSensitive: false,
    ).hasMatch(value)) {
      value = value
          .replaceFirst(
            RegExp(
              r'\s+(?:مسلسل|فيلم|مسلسلة|برنامج|انمي|أنمي|movie|series|anime)$',
              caseSensitive: false,
            ),
            '',
          )
          .trim();
    }
    return value.isEmpty ? query : value;
  }

  static final _releaseYear = RegExp(r'\s+\(?(?:19|20)\d{2}\)?$');

  static List<String> searchQueries(String title) {
    final query = searchTitleFrom(title);
    final bare = _stripTypePrefix(query);
    final noYear = bare.replaceFirst(_releaseYear, '').trim();
    final withoutArticle = noYear
        .replaceFirst(RegExp(r'^(?:the|a|an)\s+', caseSensitive: false), '')
        .trim();
    final withoutPart = noYear
        .replaceFirst(
          RegExp(
            r'\s*[-–:]?\s*(?:part|chapter)\s*\d+\s*$',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    final withoutArabicPart = noYear
        .replaceFirst(RegExp(r'\s*[-–:]?\s*(?:الجزء|جزء)\s+[^\s]+.*$'), '')
        .trim();
    final withoutMovieSuffix = noYear
        .replaceFirst(
          RegExp(r'(?:\s+|\s*[:–—-]\s*)the movie$', caseSensitive: false),
          '',
        )
        .trim();
    final words = noYear
        .split(RegExp(r'[\s:–-]+'))
        .where((word) => word.length >= 3)
        .toList();
    final longestWord = words.fold(
      '',
      (longest, word) => word.length > longest.length ? word : longest,
    );
    return [
          // The card label ("مسلسل From") is how the mirror tags the entry; the
          // bare form only finds it when it happens to be early in the list.
          query,
          bare,
          noYear,
          titleSearchFallback(noYear),
          withoutMovieSuffix,
          if (withoutArticle.isNotEmpty) withoutArticle,
          if (withoutPart.isNotEmpty) withoutPart,
          if (withoutArabicPart.isNotEmpty) withoutArabicPart,
          if (words.length > 1) longestWord,
        ]
        .map((term) => term.trim())
        .where((term) => term.isNotEmpty)
        .toSet()
        .toList();
  }

  static final RegExp _searchCacheWhitespace = RegExp(r'\s+');

  static String _searchCacheKey(String base, String query, int page) {
    final normalizedQuery = query
        .toLowerCase()
        .replaceAll(_searchCacheWhitespace, ' ')
        .trim();
    return '$base|$normalizedQuery#p$page';
  }

  static MirrorSearchPage<MirrorResult> parseSearchPage(String html, Uri base) {
    if (html.trim().isEmpty) {
      return const MirrorSearchPage(status: MirrorSearchPageStatus.empty);
    }

    final document = html_parser.parse(html);
    final rawCards = document.querySelectorAll('.postDiv').length;
    final hasExplicitNext =
        document.querySelector(
          'a.next[href], a[rel="next"][href], '
          '.pagination a[href*="paged="]',
        ) !=
        null;
    final hasMorePages = rawCards >= _searchPageSize || hasExplicitNext;
    final results = _parseSearchDocument(document, base);
    if (results.isEmpty) {
      return MirrorSearchPage(
        status: rawCards > 0
            ? MirrorSearchPageStatus.invalidDom
            : MirrorSearchPageStatus.empty,
        hasMorePages: hasMorePages,
      );
    }

    return MirrorSearchPage(
      status: MirrorSearchPageStatus.results,
      items: results,
      hasMorePages: hasMorePages,
    );
  }

  Future<MirrorSearchPage<MirrorResult>> _search(
    String query, {
    int page = 1,
  }) async {
    var cacheKey = _searchCacheKey(_base, query, page);
    final cached = _searchCache.get(cacheKey);
    if (cached != null) return cached;

    try {
      await _loadSessionOverrides();
      final firstHost = _base;
      var searchUrl = searchPageUrl(_searchUrl(query), page);
      var html = await _fetchHtml(searchUrl, referer: '$_base/');
      if (html == null && firstHost != _base) {
        searchUrl = searchPageUrl(_searchUrl(query), page);
        html = await _fetchHtml(searchUrl, referer: '$_base/');
      }
      if (html == null) {
        return MirrorSearchPage(
          status: _isCoolingDown
              ? MirrorSearchPageStatus.challenge
              : MirrorSearchPageStatus.unavailable,
        );
      }

      var result = parseSearchPage(html, Uri.parse('$_base/'));
      // An empty, valid search page means this term has no results. Retrying it
      // doubles the common miss path; retry only malformed/transient markup.
      if (result.status == MirrorSearchPageStatus.invalidDom &&
          !_isCoolingDown) {
        final retry = await _fetchHtml(searchUrl, referer: '$_base/');
        if (retry != null) {
          result = parseSearchPage(retry, Uri.parse('$_base/'));
        }
      }
      if (result.status == MirrorSearchPageStatus.results) {
        cacheKey = _searchCacheKey(_base, query, page);
        _searchCache.put(cacheKey, result);
      }
      AppLogger.info(
        'Mirror',
        'Search "$query" p$page → ${result.items.length} results '
            '(${result.status.name})',
      );
      return result;
    } catch (error) {
      AppLogger.warning('Mirror', 'Search fetch failed: $error');
      return const MirrorSearchPage(status: MirrorSearchPageStatus.unavailable);
    }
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
    final title =
        RegExp(
          r'<title[^>]*>([\s\S]{0,200}?)</title>',
          caseSensitive: false,
        ).firstMatch(html)?.group(1)?.trim().toLowerCase() ??
        '';

    if (title.isNotEmpty && _waitPageTitle.hasMatch(title)) return true;

    // No title at all and a small body: nothing usable is in there.
    if (title.isEmpty && html.length < 20000) return true;
    return false;
  }

  /// True when the player document is only the token-refusal note.
  ///
  /// The mirror answers a stale `player_token` with a 14-byte body
  /// (`Token Expired!`) and `200`. That is not a login/JSON body, and retrying
  /// the same token can never succeed — the episode page has to mint new ones.
  static bool looksLikeExpiredTokenPage(String html) {
    final trimmed = html.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.length < 120) {
      final lower = trimmed.toLowerCase();
      if (lower.contains('token expired') ||
          lower.contains('expired token') ||
          lower.contains('انتهت صلاحية')) {
        return true;
      }
    }
    final title =
        RegExp(
          r'<title[^>]*>([\s\S]{0,200}?)</title>',
          caseSensitive: false,
        ).firstMatch(trimmed)?.group(1)?.trim().toLowerCase() ??
        '';
    return title.contains('token expired');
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

    // Prefer the requested season page when it is indexed. Some overview pages
    // also expose inline episodes; use them as a fallback if that season link is
    // absent or its page could not be parsed.
    final seasons = _parseSeasonLinks(seriesHtml);
    var episodes = const <MirrorEpisodeLink>[];
    final season = _pickSeason(seasons, seasonNumber);
    if (season != null) {
      final seasonHtml = await _fetchHtml(season.url, referer: seriesUrl);
      if (seasonHtml != null) episodes = _parseEpisodeLinks(seasonHtml);
    }
    if (episodes.isEmpty) episodes = _parseEpisodeLinks(seriesHtml);
    if (episodes.isEmpty) return null;

    await MirrorIndexCache.instance.putEpisodes(
      seriesUrl,
      seasonNumber,
      episodes,
    );
    return _pickEpisodeUrl(episodes, episodeNumber);
  }

  /// Picks only an explicitly numbered episode; DOM order is not numbering.
  static String? _pickEpisodeUrl(
    List<MirrorEpisodeLink> episodes,
    int episodeNumber,
  ) {
    for (final episode in episodes) {
      if (episode.number == episodeNumber) return episode.url;
    }
    return null;
  }

  /// Episode/movie page → ordered `/video_player?player_token=…` URLs.
  ///
  /// Tokens are single-use, so nothing is cached here. [cacheBuster] adds a
  /// unique query to the content document: the mirror then mints a fresh pair
  /// instead of answering with the same (already consumed) one. It defaults to
  /// true for playback resolution because measured rounds showed the busted
  /// document always minted a usable first token.
  Future<List<String>> _playerTokens(
    String pageUrl, {
    bool cacheBuster = true,
  }) async {
    var requestUrl = pageUrl;
    if (cacheBuster) {
      final stamp = DateTime.now().microsecondsSinceEpoch;
      requestUrl = pageUrl.contains('?')
          ? '$pageUrl&_hwv=$stamp'
          : '$pageUrl?_hwv=$stamp';
    }
    final html = await _fetchHtml(requestUrl, referer: '$_base/');
    if (html == null) return const [];

    final tokens = _extractPlayerTokens(html);
    AppLogger.debug(
      'Mirror',
      'Page ${Uri.parse(pageUrl).path} → ${tokens.length} watch servers',
    );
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

  /// The headers plus the session, for a document navigation.
  ///
  /// Identity must match what the client really is. The captured final-host
  /// navigation (Chrome 158) sends the effective User-Agent and its own
  /// low-entropy client hints; it never advertises Brave while the request is
  /// plain Chrome, and the iOS client is Safari. Native Dart cannot synthesize
  /// `navigator.userAgentData`, so [mirrorDocumentHeaders] sends the honest
  /// User-Agent and no invented high-entropy hints.
  Map<String, String> _documentHeaders({
    required String accept,
    bool includeCookie = true,
  }) => {
    ...mirrorDocumentHeaders(
      userAgent: _userAgent.isNotEmpty ? _userAgent : BaseService.userAgent,
      accept: accept,
      cookie: includeCookie ? _cookie : null,
    ),
    'sec-fetch-dest': 'document',
    'sec-fetch-mode': 'navigate',
    'sec-fetch-site': _isGatewayHost(_base) ? 'cross-site' : 'same-origin',
  };

  Future<String?> _get({required String playerUrl, required String referer}) {
    return _fetchHtml(playerUrl, referer: referer);
  }

  Future<String?> _fetchHtml(String url, {String? referer}) async {
    await _loadSessionOverrides();
    final response = await _net.get(
      url,
      isFullUrl: true,
      referer: referer,
      headers: _documentHeaders(
        accept: 'text/html,application/xhtml+xml;q=0.9,*/*;q=0.8',
      ),
    );
    if (!response.isSuccess) {
      if (await _adoptRedirect(response, url)) return null;
      if (_looksLikeChallenge(response.statusCode, response.data)) {
        _startCooldown(response.statusCode, response.data);
        if (_challengeUntil != null) {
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
        }
      } else {
        AppLogger.warning('Mirror', 'HTTP ${response.statusCode} for $url');
      }
      return null;
    }

    // A challenge can also arrive as `200` with the wait document. Returning it
    // as content made the page look like "no results" instead of "blocked".
    if (mirrorChallengePage(200, response.data)) {
      _startCooldown(200, response.data);
      AppLogger.warning(
        'Mirror',
        'Wait/challenge document answered 200 for $url (${response.data.length} '
            'chars) — not treating it as content',
      );
      return null;
    }

    return response.data;
  }

  /// Reads the `Location` of a `301`/`302` that was answered without body.
  ///
  /// The FastResponse carries no headers, so the redirect-only copy of a URL
  /// that just answered `301` is re-asked for its `Location`.
  Future<String?> _redirectTarget(String url) async {
    final response = await _net.get(
      url,
      isFullUrl: true,
      headers: {
        ..._documentHeaders(
          accept: 'text/html,application/xhtml+xml;q=0.9,*/*;q=0.8',
          includeCookie: false,
        ),
        ..._redirectOnly,
      },
    );
    if (!response.isSuccess) return null;
    final match = RegExp(
      r'''location:\s*(\S+)''',
      caseSensitive: false,
    ).firstMatch(response.data);
    if (match == null) return null;
    final target = Uri.tryParse(
      Uri.parse(url).resolve(match.group(1)!).toString(),
    );
    if (target == null ||
        !target.isScheme('https') ||
        target.host.isEmpty ||
        target.userInfo.isNotEmpty) {
      return null;
    }
    return target.toString();
  }

  /// Handles a retired host: adopts the documented replacement in [_base].
  ///
  /// Only a content host is adopted, and only from its bare root or from a path
  /// one of our own pages lives under — a gateway answers every other URL with
  /// a `403`, which is indistinguishable from a real refusal until a `301` is
  /// what came back (measured).
  Future<bool> _adoptRedirect(FastResponse response, String url) async {
    final host = Uri.tryParse(url)?.host.toLowerCase();
    if (host == null ||
        response.statusCode < 300 ||
        response.statusCode >= 400) {
      return false;
    }
    final isRoot = Uri.parse(url).path.length <= 1;
    if (!isRoot && !_looksLikeRedirect(response)) return false;

    final target = await _redirectTarget(isRoot ? '$_base/' : url);
    final next = target == null ? null : await _destinationHost(target);
    if (next == null || next == _base) return false;

    AppLogger.info('Mirror', 'Host $host moved to $next, adopting it');
    _retire();
    _base = next;
    _discoveryDone = true;
    return true;
  }

  /// Follows [seed]'s redirect chain to a content host (null when it is one).
  Future<String?> _destinationHost(String seed) async {
    return resolveFaselDestination([seed], (s) async {
      try {
        final response = await _net
            .get(
              s,
              isFullUrl: true,
              headers: {
                ..._documentHeaders(accept: 'text/html', includeCookie: false),
                ..._redirectOnly,
              },
            )
            .timeout(const Duration(seconds: 15));
        return (status: response.statusCode, uri: Uri.tryParse(response.url));
      } catch (error) {
        AppLogger.debug('Mirror', 'Redirect from $s failed: $error');
        return (status: 0, uri: null);
      }
    });
  }

  /// A body-less response, i.e. the redirect page and not a challenge.
  static bool _looksLikeRedirect(FastResponse response) =>
      response.data.length < 2000 &&
      !_looksLikeChallenge(response.statusCode, response.data);

  /// Session overrides resolved from shared preferences, so a Cloudflare
  /// `cf_clearance` cookie can be pasted without rebuilding the app
  /// (preference keys: `mirror_cookie`, `mirror_ua`).
  String? _cookieOverride;
  String? _userAgentOverride;
  bool _overridesLoaded = false;

  String get _cookie => _cookieOverride ?? _sessionCookie;
  String get _userAgent => _userAgentOverride ?? _sessionUserAgent;

  Future<void> _loadSessionOverrides({bool force = false}) async {
    if (_overridesLoaded && !force) return;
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
  ///
  /// `403` is the ordinary refusal. A `409` is the same class: the gateway
  /// answers it for any request carrying a query while only its bare root is
  /// redirecting (measured), so it must cool the host down and hand over to the
  /// renderer exactly like a challenge — not be swallowed as a network error.
  static bool _looksLikeChallenge(int status, String body) {
    if (status != 403 && status != 409 && status != 503) return false;
    if (status == 409) {
      return body.isEmpty ||
          body.contains('Just a moment') ||
          body.contains('challenge-platform') ||
          body.contains('cf_chl');
    }
    return body.contains('Just a moment') ||
        body.contains('cf_chl') ||
        body.contains('challenge-platform');
  }

  // ── Parsing ─────────────────────────────────────────────────────────────────

  static final RegExp _searchTypePrefix = RegExp(
    r'^(فيلم|movie|مسلسل|مسلسلة|برنامج|series)\s',
    caseSensitive: false,
  );
  static final RegExp _searchSeriesQualityMarker = RegExp(
    r'(?:الموسم|موسم|حلقة|حلقات)',
  );
  static final RegExp _searchEnglishSeasonMarker = RegExp(
    r'\bseason\b',
    caseSensitive: false,
  );

  static List<MirrorResult> parseSearchResults(String html, Uri base) =>
      _parseSearchDocument(html_parser.parse(html), base);

  static List<MirrorResult> _parseSearchDocument(
    html_dom.Document document,
    Uri base,
  ) {
    final results = <MirrorResult>[];
    final seen = <Uri>{};
    for (final card in document.querySelectorAll('.postDiv')) {
      final heading = card.querySelector('.h1');
      final title = heading?.text.trim() ?? '';
      if (title.isEmpty) continue;
      // Catalog paths vary by category. Use the card's explicit label/metadata,
      // never infer that every entry in a catalog is a movie or a series.
      final type = _searchTypePrefix.firstMatch(title)?.group(1)?.toLowerCase();
      final bool? isSeries;
      if (type != null) {
        isSeries = type != 'فيلم' && type != 'movie';
      } else if (_searchSeriesQualityMarker.hasMatch(
            card.querySelectorAll('.quality').map((e) => e.text).join(' '),
          ) ||
          parseEpisodeMarkers(title).season != null ||
          _searchEnglishSeasonMarker.hasMatch(title)) {
        isSeries = true;
      } else {
        // An anime label alone does not distinguish a feature from a series.
        // Keep the card with an unknown type and let exact-title matching
        // decide; dropping it made every unlabelled anime card invisible.
        isSeries = null;
      }
      for (final anchor in card.querySelectorAll('a[href]')) {
        // Ignore genre/navigation links that do not contain the title.
        if (!anchor.querySelectorAll('.h1').contains(heading)) continue;
        final href = Uri.tryParse(anchor.attributes['href']!);
        if (href == null) continue;
        final url = base.resolveUri(href);
        if (!const {'http', 'https'}.contains(url.scheme) ||
            !ApiCache.isCatalogueUrl(url.toString()) ||
            url.pathSegments.isEmpty) {
          continue;
        }
        if (seen.add(url)) {
          results.add(
            MirrorResult(url: url.toString(), title: title, isSeries: isSeries),
          );
        }
        break;
      }
    }
    return results;
  }

  List<MirrorEpisodeLink> _parseEpisodeLinks(String html) =>
      parseEpisodeLinks(html, Uri.parse('$_base/'));

  static String? _firstNonEmpty(Iterable<String?> values) {
    for (final value in values) {
      if (value != null && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  static String? _locationUrl(String? source) {
    if (source == null || source.isEmpty) return null;
    final match = RegExp(
      r'''(?:window\.)?location(?:\.href)?\s*=\s*['\"]([^'\"]+)['\"]|(?:window\.)?location\.(?:assign|replace)\(\s*['\"]([^'\"]+)['\"]''',
      caseSensitive: false,
    ).firstMatch(source);
    return match?.group(1) ?? match?.group(2);
  }

  static List<MirrorEpisodeLink> parseEpisodeLinks(String html, Uri base) {
    final byUrl = <String, MirrorEpisodeLink>{};
    final root = html_parser.parse(html);
    final elements = root.querySelectorAll(
      '#epAll a[href], #epAll [data-href], #epAll [data-url], '
      '#epAll [onclick], a.episode[href], [data-episode][href]',
    );
    for (final element in elements) {
      final rawUrl = _firstNonEmpty([
        element.attributes['href'],
        element.attributes['data-href'],
        element.attributes['data-url'],
        _locationUrl(element.attributes['onclick']),
      ]);
      final href = rawUrl == null ? null : Uri.tryParse(rawUrl);
      if (href == null) continue;
      final uri = base.resolveUri(href);
      if (!const {'http', 'https'}.contains(uri.scheme)) continue;
      final url = uri.toString();
      final label = element.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      final number =
          parseEpisodeMarkers(label).episode ??
          _ordinalNumber(label) ??
          _arabicNumber(label) ??
          _markersFromUrl(url).episode;
      final candidate = MirrorEpisodeLink(
        url: url,
        label: label,
        number: number,
      );
      final previous = byUrl[url];
      // Prefer the duplicate that carries an explicit ordinal. A decorative
      // image link often precedes the labelled link for the same episode.
      if (previous == null || (previous.number == null && number != null)) {
        byUrl[url] = candidate;
      }
    }
    return byUrl.values.toList(growable: false);
  }

  List<MirrorSeasonLink> _parseSeasonLinks(String html) =>
      parseSeasonLinks(html, Uri.parse('$_base/'));

  static List<MirrorSeasonLink> parseSeasonLinks(String html, Uri base) {
    final seasons = <MirrorSeasonLink>[];
    final seen = <String>{};
    for (final tile
        in html_parser
            .parse(html)
            .querySelectorAll(
              '.seasonDiv, [data-season][href], [data-season][data-href], '
              '[data-season][data-url]',
            )) {
      final rawUrl = _firstNonEmpty([
        tile.attributes['href'],
        tile.attributes['data-href'],
        tile.attributes['data-url'],
        tile.querySelector('a[href]')?.attributes['href'],
        _locationUrl(tile.attributes['onclick']),
      ]);
      final href = rawUrl == null ? null : Uri.tryParse(rawUrl);
      if (href == null) continue;
      final uri = base.resolveUri(href);
      if (!const {'http', 'https'}.contains(uri.scheme)) continue;
      final url = uri.toString();
      if (!seen.add(url)) continue;
      final label = (tile.querySelector('.title')?.text ?? tile.text)
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final number =
          parseEpisodeMarkers(label).season ??
          _ordinalNumber(label) ??
          rtlLabelOrder(label)?.first ??
          _arabicNumber(label) ??
          _markersFromUrl(url).season;
      int? viewCount;
      for (final span in tile.querySelectorAll('span')) {
        if (span.querySelector('i.fa-eye') == null) continue;
        viewCount = _parseViewCount(span.text);
        break;
      }
      seasons.add(
        MirrorSeasonLink(
          url: url,
          label: label,
          number: number,
          viewCount: viewCount,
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
    // Unknown labels are not season numbers; list order may be newest first.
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
      isSeries =
          RegExp(r'الحلقة|الموسم').hasMatch(markerText) || episodeRaw != null;
    }

    int? episodeNumber = episodeRaw;
    if (isSeries && episodeNumber == null && data.episodes.isNotEmpty) {
      // The watch URL the player was opened with identifies the item exactly;
      // the page it came from is the next best handle.
      final selfUrl = watchUrlHint ?? data.titlePageUrl;
      final selfId = HtmlParser.extractIdFromUrl(selfUrl ?? '');
      final index = data.episodes.indexWhere((e) {
        if (e.watchUrl.isEmpty) return false;
        if (selfId != null && selfId.isNotEmpty) {
          return HtmlParser.extractIdFromUrl(e.watchUrl) == selfId;
        }
        return data.title.contains(e.title);
      });
      if (index >= 0) {
        final episode = data.episodes[index];
        episodeNumber =
            parseEpisodeMarkers(episode.title).episode ??
            _arabicNumber(episode.title) ??
            _markersFromUrl(episode.watchUrl).episode;
      }
    }

    if (isSeries && (seasonRaw == null || episodeNumber == null)) return null;
    return _MirrorContext(
      seriesTitle: searchTitleFrom(title),
      isSeries: isSeries,
      seasonNumber: isSeries ? seasonRaw : null,
      episodeNumber: isSeries ? episodeNumber : null,
    );
  }

  /// Episode/season numbers taken from the watch URL.
  ///
  /// Only explicit label markers are ordinals. Provider `episode_id` and
  /// `season_id` identify records and must not be treated as episode numbers.
  static ({int? season, int? episode}) _markersFromUrl(String? url) {
    if (url == null || url.isEmpty) return (season: null, episode: null);

    // Slugs separate words with `-`, so normalise them to spaces before the
    // Arabic markers can match (`…-الحلقة-3`).
    final decoded = decodeUrlSafely(url).replaceAll(RegExp(r'[-–_]'), ' ');
    final markers = parseEpisodeMarkers(decoded);
    return (season: markers.season, episode: markers.episode);
  }

  /// Returns only a title-name match. Search ranking and typo similarity can
  /// otherwise resolve a broad query to a different movie or series. Punctuation
  /// such as `:` and `-` is normalized to a word boundary by [_normalize].
  static MirrorResult? bestSearchMatch(
    List<MirrorResult> results,
    String query, {
    required bool isSeries,
  }) {
    final target = _titleIdentity(query, isSeries: isSeries);
    if (target.name.isEmpty) return null;

    final sameType = <MirrorResult>[];
    final anyType = <MirrorResult>[];
    final years = <String?>{};
    for (final result in results) {
      final candidate = _titleIdentity(result.title, isSeries: isSeries);
      if (candidate.name != target.name) continue;
      if (target.year != null &&
          candidate.year != null &&
          candidate.year != target.year) {
        continue;
      }
      anyType.add(result);
      years.add(candidate.year);
      // A card the catalogue did not label is not a type mismatch.
      if (result.isSeries == null || result.isSeries == isSeries) {
        sameType.add(result);
      }
    }
    if (anyType.isEmpty) return null;

    if (sameType.isNotEmpty) {
      if (target.year != null) {
        for (final result in sameType) {
          final candidate = _titleIdentity(result.title, isSeries: isSeries);
          if (candidate.year == target.year) return result;
        }
      }
      // Without a release year, multiple remakes are ambiguous; never let the
      // server's search order choose a different film for the viewer.
      return years.length == 1 ? sameType.first : null;
    }
    // The catalogue labelled this title the other way (anime features are
    // routinely listed as series and vice versa): only an exact, unique name may
    // cross the type line, and a wrong-kind page fails later before playback.
    // A requested release year must still match exactly; otherwise a same-name
    // entry of another year could be chosen.
    final crossType = <MirrorResult>[];
    for (final result in anyType) {
      if (target.year != null) {
        final candidate = _titleIdentity(result.title, isSeries: isSeries);
        if (candidate.year != target.year) continue;
      }
      crossType.add(result);
    }
    return crossType.length == 1 ? crossType.first : null;
  }

  static ({String name, String? year}) _titleIdentity(
    String title, {
    required bool isSeries,
  }) {
    final identity = _splitYear(
      _normalize(_stripTypePrefix(searchTitleFrom(title))),
    );
    if (!isSeries && identity.name == 'f1 the movie') {
      return (name: 'f1', year: identity.year ?? '2025');
    }
    return identity;
  }

  /// Splits a normalized title into (name, release year).
  ///
  /// A four-digit number that is the whole title ("1917") is a name, not a
  /// year. The year may also sit before a trailing Arabic part marker.
  static ({String name, String? year}) _splitYear(String normalized) {
    final trailing = RegExp(
      r'\s+\(?((?:19|20)\d{2})\)?$',
    ).firstMatch(normalized);
    if (trailing != null) {
      final name = normalized.substring(0, trailing.start).trim();
      if (name.isNotEmpty) return (name: name, year: trailing.group(1));
    }
    final inner = RegExp(
      r'(?:^|\s)((?:19|20)\d{2})(?=\s|$)',
    ).firstMatch(normalized);
    if (inner != null) {
      final rest =
          (normalized.substring(0, inner.start) +
                  normalized.substring(inner.end))
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
      if (rest.isNotEmpty) return (name: rest, year: inner.group(1));
    }
    return (name: normalized, year: null);
  }

  // ── Helpers ─────────────────────────────────────────────────────────────────

  String _searchQuery(String title) => searchTitleFrom(title);

  static String _mintContextKey(
    String title,
    bool isSeries,
    int? seasonNumber,
    int? episodeNumber,
  ) => [
    isSeries ? 's' : 'm',
    _normalize(searchTitleFrom(title)),
    isSeries ? (seasonNumber ?? 0) : 0,
    isSeries ? (episodeNumber ?? 0) : 0,
  ].join('|');

  _MirrorPlayback _rememberPlayback(
    String contextKey,
    _MirrorPlayback playback,
  ) {
    // The premium rewrite happens here, inside extraction, so the player only
    // consumes URLs and never rewrites them. The official master stays in the
    // map as the internal fallback entry.
    final qualities = withPremiumMaster(playback.qualities);
    _lastMintPage = playback.playerPage;
    _rememberMint(
      contextKey: contextKey,
      contentPage: playback.contentPage,
      playerPage: playback.playerPage,
      qualities: qualities,
    );
    return (
      qualities: qualities,
      contentPage: playback.contentPage,
      playerPage: playback.playerPage,
    );
  }

  void _rememberMint({
    required String contextKey,
    required String contentPage,
    required String playerPage,
    required Map<String, String> qualities,
  }) {
    final streamUrls = <String>{};
    for (final url in qualities.values) {
      if (url.isEmpty) continue;
      streamUrls.add(url);
    }
    _mintRegistry.remember(
      contextKey: contextKey,
      contentPage: contentPage,
      playerPage: playerPage,
      streamUrls: streamUrls,
    );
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

  String _unescapeHtml(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&#8211;', '–')
      .replaceAll('&#039;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  /// Normalizes text and supported separators for exact title-name comparison.
  static String _normalize(String input) => titleSearchFallback(
    input
        .toLowerCase()
        // Tashkeel/tatweel never distinguish two works.
        .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '')
        // The mirror serves &#8217; for apostrophes while the app source writes
        // U+0027; every quote form becomes one separator on both sides.
        .replaceAll(
          RegExp('[\u0027\u2018\u2019\u201B\u2032\u00B4\u02BC`]'),
          ' ',
        ),
  );

  static final Map<String, int> _arabicOrdinals = {
    'الاول': 1,
    'الأول': 1,
    'اول': 1,
    'أول': 1,
    'الأولى': 1,
    'الاولى': 1,
    'اولى': 1,
    'أولى': 1,
    'الحادي': 1,
    'الحادية': 1,
    'الثاني': 2,
    'الثانى': 2,
    'ثاني': 2,
    'الثالث': 3,
    'ثالث': 3,
    'الرابع': 4,
    'رابع': 4,
    'الخامس': 5,
    'خامس': 5,
    'السادس': 6,
    'سادس': 6,
    'السابع': 7,
    'سابع': 7,
    'الثامن': 8,
    'ثامن': 8,
    'التاسع': 9,
    'تاسع': 9,
    'العاشر': 10,
    'عاشر': 10,
    'الحادي عشر': 11,
    'الحادية عشرة': 11,
    'الحادية عشر': 11,
    'الثاني عشر': 12,
    'الثانية عشرة': 12,
    'الثالث عشر': 13,
    'الرابع عشر': 14,
    'الخامس عشر': 15,
    'السادس عشر': 16,
    'السابع عشر': 17,
    'الثامن عشر': 18,
    'التاسع عشر': 19,
    'العشرون': 20,
    'العشرين': 20,
  };

  static int? _ordinalNumber(String raw) {
    final key = raw
        .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '')
        .replaceAll(RegExp(r'[\-–—_.:]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (key.isEmpty) return null;
    final direct =
        _arabicOrdinals[key] ?? _arabicOrdinals[key.replaceFirst('ال', '')];
    if (direct != null) return direct;

    final parts = rtlLabelOrder(key);
    if (parts == null || parts.isEmpty) return null;
    if (parts.length == 1) return parts.first;
    final unit = parts.first;
    final ten = parts.last;
    if (unit >= 1 && unit <= 9 && ten >= 10 && ten <= 90) return unit + ten;
    return null;
  }

  /// Parses plain or localized view counts such as `264٬922` and `٢٦٤٬٩٢٢`.
  static int? _parseViewCount(String raw) {
    final western = raw.replaceAllMapped(RegExp(r'[٠-٩۰-۹]'), (match) {
      final code = match.group(0)!.codeUnitAt(0);
      final value = code >= 0x06f0 ? code - 0x06f0 : code - 0x0660;
      return String.fromCharCode(0x30 + value);
    });
    final digits = western.replaceAll(RegExp(r'[^0-9]'), '');
    return digits.isEmpty ? null : int.tryParse(digits);
  }

  static int? _arabicNumber(String? raw) {
    if (raw == null) return null;
    final value = raw.trim();
    if (value.isEmpty) return null;

    final direct = int.tryParse(value);
    if (direct != null) return direct;

    // Arabic-Indic and Eastern Arabic/Persian digits → Western digits.
    final western = value.split('').map((char) {
      final code = char.codeUnitAt(0);
      if (code >= 0x0660 && code <= 0x0669) {
        return String.fromCharCode(code - 0x0660 + 0x30);
      }
      if (code >= 0x06f0 && code <= 0x06f9) {
        return String.fromCharCode(code - 0x06f0 + 0x30);
      }
      return char;
    }).join();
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
