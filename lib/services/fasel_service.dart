import 'dart:async';
import 'package:dio/dio.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/models/watch_data.dart';
import 'package:fasel_plus/core/utils/html_parser.dart';
import 'package:fasel_plus/core/utils/bounded_cache.dart';
import 'package:fasel_plus/core/utils/app_logger.dart';
// import 'package:flutter_inappwebview/flutter_inappwebview.dart'; // Removed due to Windows build issues

import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/services/auth_service.dart';
import 'package:fasel_plus/services/watchlist_service.dart';
import 'package:fasel_plus/services/content_service.dart';
import 'package:fasel_plus/services/home_service.dart';
import 'package:fasel_plus/services/explore_service.dart';
import 'package:fasel_plus/services/page_service.dart';
import 'package:fasel_plus/services/watch_progress_manager.dart';
import 'package:fasel_plus/services/watch_scraper.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';

/// Main service facade that combines all API functionality.
/// This provides a unified API while internally delegating to specialized services.
class FaselService extends BaseService {
  // Singleton instance
  static final FaselService _instance = FaselService._internal();
  factory FaselService() => _instance;

  // Specialized modular services
  late final AuthService auth;
  late final WatchlistService watchlist;
  late final ContentService content;
  late final HomeService home;
  late final ExploreService explore;
  late final PageService page;
  late final WatchScraper _fastScraper;

  /// Stream source: the FaselHD mirror serves the actual HLS qualities while
  /// faselplus.ac keeps providing metadata (posters, titles, history).
  final MirrorStreamService _mirror = MirrorStreamService();

  // Stream URL cache: watchUrl â†’ (WatchPageData, timestamp)
  final BoundedCache<String, (WatchPageData, DateTime)> _watchPageCache =
      BoundedCache(maxSize: 30);
  static const _cacheTtl = Duration(minutes: 5);

  // Fast resolved stream URL cache: watchUrl → (streamUrl, resolvedAt).
  // Used for ultra-fast short-circuit when only the stream URL is needed.
  // The mirror signs its m3u8 links, so entries expire with the same window
  // as the watch-page cache instead of living forever and failing to open.
  final BoundedCache<String, (String, DateTime)> _resolvedStreamUrls =
      BoundedCache(maxSize: 50);
  final BoundedCache<String, (String, DateTime)>
  _resolvedStreamUrlsByPlaybackId = BoundedCache(maxSize: 80);

  /// Fresh (non-expired) stream URL for [key], or null. Stale entries are
  /// evicted on read so an expired signature can never reach a player.
  String? _freshStreamUrl(
    BoundedCache<String, (String, DateTime)> cache,
    String key,
  ) {
    final entry = cache.get(key);
    if (entry == null) return null;
    if (DateTime.now().difference(entry.$2) >= _cacheTtl) {
      cache.remove(key);
      return null;
    }
    return entry.$1;
  }

  /// Stores a freshly resolved stream URL with its resolution time.
  void _storeStreamUrl(
    BoundedCache<String, (String, DateTime)> cache,
    String key,
    String url,
  ) {
    if (url.isEmpty) return;
    cache.put(key, (url, DateTime.now()));
  }

  // Request deduplication: prevent simultaneous fetches for same URL
  final Map<String, Completer<WatchPageData?>> _inFlightRequests = {};
  final Map<String, Completer<WatchPageData?>> _inFlightStartupRequests = {};
  final Map<String, Future<String?>> _inFlightStreamResolutions = {};

  UserProfile? get currentProfile => auth.currentProfile;

  FaselService._internal() {
    auth = AuthService();
    watchlist = WatchlistService();
    content = ContentService();
    home = HomeService();
    explore = ExploreService();
    page = PageService();
    _fastScraper = WatchScraper();

    // Initialize Watch Progress Resend Pipeline (non-blocking)
    WatchProgressManager().init(watchlist);
  }

  // ============================================================
  // DELEGATE: AUTHENTICATION & PROFILES
  // ============================================================
  Future<bool> login(String email, String password) =>
      auth.login(email, password);
  Future<bool> logout() => auth.logout();
  Future<bool> updateProfile({
    required String uuid,
    required String name,
    required String avatarPath,
    String restrictions = 'default',
    bool autoplay = true,
  }) => auth.updateProfile(
    uuid: uuid,
    name: name,
    avatarPath: avatarPath,
    restrictions: restrictions,
    autoplay: autoplay,
  );
  Future<AccountSettingsBundle?> fetchAccountSettingsBundle() =>
      auth.fetchAccountSettingsBundle();
  Future<bool> updateAccountInfo({
    required String firstName,
    required String lastName,
    required String phone,
    required String pin,
  }) => auth.updateAccountInfo(
    firstName: firstName,
    lastName: lastName,
    phone: phone,
    pin: pin,
  );
  Future<bool> resetPassword({
    required String currentPassword,
    required String newPassword,
  }) => auth.resetPassword(
    currentPassword: currentPassword,
    newPassword: newPassword,
  );
  Future<List<UserProfile>> fetchProfiles() => auth.fetchProfiles();
  Future<bool> selectProfile(String uuid) => auth.selectProfile(uuid);

  // ============================================================
  // DELEGATE: WATCHLIST
  // ============================================================
  Future<bool> addToWatchlist({
    required String titleId,
    required String type,
    required String section,
  }) =>
      watchlist.addToWatchlist(titleId: titleId, type: type, section: section);
  Future<bool> removeFromWatchlist(String titleId) =>
      watchlist.removeFromWatchlist(titleId);
  Future<Set<String>> fetchWatchlistIds(String type) =>
      watchlist.fetchWatchlistIds(type);
  Future<List<Movie>> fetchWatchlist(String type) =>
      watchlist.fetchWatchlist(type);

  static String? extractIdFromUrl(String url) =>
      HtmlParser.extractIdFromUrl(url);

  // ============================================================
  // DELEGATE: EXPLORE
  // ============================================================
  Future<List<Movie>> fetchExploreContent({
    String type = 'all',
    String genre = 'all',
    String year = 'all',
    String country = 'all',
    String ageRate = 'all',
    int page = 1,
  }) => explore.fetchExploreContent(
    type: type,
    genre: genre,
    year: year,
    country: country,
    ageRate: ageRate,
    page: page,
  );
  Future<List<Movie>> fetchPersonWorks({
    required String personId,
    int page = 1,
  }) => explore.fetchPersonWorks(personId: personId, page: page);
  Future<List<Movie>> fetchMostRecent({
    String type = 'movies',
    String subType = 'all',
    int page = 1,
  }) => explore.fetchMostRecent(type: type, subType: subType, page: page);

  // ============================================================
  // DELEGATE: PAGES
  // ============================================================
  Future<List<SliderSection>> fetchHomeData() => home.fetchHomeData();
  Future<List<FeaturedContent>> fetchHomeFeaturedContent() =>
      home.fetchHomeFeaturedContent();
  Future<List<Movie>> search(
    String query, {
    String type = 'all',
    int page = 1,
  }) => home.search(query, type: type, page: page);
  Future<List<Movie>> fetchSectionContent(String requestKey) =>
      home.fetchSectionContent(requestKey);

  Future<List<SliderSection>> fetchSeriesPageData() =>
      page.fetchSeriesPageData();
  Future<List<Movie>> fetchSeriesSectionContent(String requestKey) =>
      page.fetchSeriesSectionContent(requestKey);
  Future<List<FeaturedContent>> fetchSeriesFeaturedContent() =>
      page.fetchSeriesFeaturedContent();

  Future<List<SliderSection>> fetchShowsPageData() => page.fetchShowsPageData();
  Future<List<Movie>> fetchShowsSectionContent(String requestKey) =>
      page.fetchShowsSectionContent(requestKey);
  Future<List<FeaturedContent>> fetchShowsFeaturedContent() =>
      page.fetchShowsFeaturedContent();

  Future<List<SliderSection>> fetchMoviesPageData() =>
      page.fetchMoviesPageData();
  Future<List<Movie>> fetchMoviesSectionContent(String requestKey) =>
      page.fetchMoviesSectionContent(requestKey);
  Future<List<FeaturedContent>> fetchMoviesFeaturedContent() =>
      page.fetchMoviesFeaturedContent();

  Future<List<SliderSection>> fetchAnimePageData() => page.fetchAnimePageData();
  Future<List<Movie>> fetchAnimeSectionContent(String requestKey) =>
      page.fetchAnimeSectionContent(requestKey);
  Future<List<FeaturedContent>> fetchAnimeFeaturedContent() =>
      page.fetchAnimeFeaturedContent();

  Future<List<Movie>> fetchGenericContentList(String endpoint) =>
      page.fetchGenericContentList(endpoint);

  // ============================================================
  // DELEGATE: CONTENT DETAILS
  // ============================================================
  Future<ContentDetails?> fetchDetails(String url) => content.fetchDetails(url);
  Future<String?> fetchTrailerUrl(String trailerId) =>
      content.fetchTrailerUrl(trailerId);
  Future<List<Episode>> fetchSeasonEpisodes(String titleId, String seasonId) =>
      content.fetchSeasonEpisodes(titleId, seasonId);

  // ============================================================
  // WATCH HISTORY (Delegated to WatchlistService)
  // ============================================================
  Future<List<Movie>> fetchWatchHistory(String type) =>
      watchlist.fetchWatchHistory(type);
  Future<bool> removeMovieFromHistory(Movie item) =>
      watchlist.removeMovieFromHistory(item);

  Future<bool> saveWatchProgress({
    required String action,
    required String title,
    required String type,
    required String section,
    String? season,
    required String episode,
    required String playback,
    required double position,
    required int percent,
  }) => watchlist.saveWatchProgress(
    action: action,
    title: title,
    type: type,
    section: section,
    season: season,
    episode: episode,
    playback: playback,
    position: position,
    percent: percent,
  );

  Future<bool> saveWatchHistory({
    required String action,
    required String title,
    required String episode,
    required String type,
    required String section,
  }) async {
    try {
      final response = await dio.post(
        '/api/watch-history',
        data: {
          'action': action,
          'title': title,
          'episode': episode,
          'type': type,
          'section': section,
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: {'X-Requested-With': 'XMLHttpRequest', 'Accept': '*/*'},
        ),
      );

      AppLogger.info('FaselService', 'Save Watch History Status: ${response.statusCode}');
      if (response.statusCode == 200) {
        final data = response.data;
        if (data is Map && data['response'] == 'success') {
          return true;
        }
      }
    } catch (e, stack) {
      AppLogger.error('FaselService', 'Save Watch History Error', e, stack);
    }
    return false;
  }

  // ============================================================
  // WATCH PAGE DATA (In-App Player Pipeline)
  // ============================================================

  /// Fetches the watch page and extracts video stream URL via a Parallel Pipeline.
  /// Launches HTML fetch and Speculative API fetch simultaneously for maximum speed.
  ///
  /// [seriesTitleHint] / [subtitleHint] / [isSeriesHint] describe the item the
  /// player was opened from and let [MirrorStreamService] match it on the
  /// mirror host even when the watch page's own title is an episode label.
  Future<WatchPageData?> fetchWatchPageData(
    String watchUrl, {
    void Function(String)? onStreamReady,
    String? seriesTitleHint,
    String? subtitleHint,
    bool? isSeriesHint,
    int? seasonHint,
    int? episodeHint,
  }) async {
    final totalWatch = Stopwatch()..start();

    // 1. Resolve Absolute URL
    final absUrl = _toAbsoluteWatchUrl(watchUrl);
    
    // دعم إعادة التوجيه لروابط التفاصيل (/title/) لتشغيلها مباشرة في المشغل
    if (absUrl.contains('/title/')) {
      final details = await fetchDetails(absUrl);
      if (details != null) {
        final uri = Uri.tryParse(absUrl);
        final episodeIdFromUrl = uri?.queryParameters['episode_id'];
        
        String? targetUrl;
        if (details.isSeries) {
          List<Episode> epsList = details.episodes;
          if (epsList.isEmpty && details.seasons.isNotEmpty) {
            final targetSeasonId = uri?.queryParameters['season_id'] ?? details.seasons.first.id;
            epsList = await fetchSeasonEpisodes(absUrl, targetSeasonId);
          }
          
          if (episodeIdFromUrl != null && episodeIdFromUrl.isNotEmpty) {
            final match = epsList.firstWhere(
              (e) => e.watchUrl.contains(episodeIdFromUrl) || HtmlParser.extractIdFromUrl(e.watchUrl) == episodeIdFromUrl,
              orElse: () => epsList.isNotEmpty ? epsList.first : Episode(title: '', watchUrl: ''),
            );
            targetUrl = match.watchUrl;
          } else {
            targetUrl = epsList.isNotEmpty ? epsList.first.watchUrl : null;
          }
        } else {
          targetUrl = details.watchUrl;
        }
        
        if (targetUrl != null && targetUrl.isNotEmpty) {
          final data = await fetchWatchPageData(targetUrl, onStreamReady: onStreamReady);
          if (data != null) {
            return data.copyWith(
              seasons: details.seasons,
              episodes: details.episodes.isNotEmpty ? details.episodes : data.episodes,
              titlePageUrl: absUrl,
            );
          }
        }
      }
      return null;
    }

    final cacheKey = _cacheKeyForWatchUrl(absUrl);
    final uri = Uri.tryParse(absUrl);
    final playbackIdFromUrl = uri?.queryParameters['playback'];
    String? prewarmedStreamUrl;

    // 2. Full Watch Page Cache
    final cached = _watchPageCache.get(cacheKey);
    if (cached != null &&
        DateTime.now().difference(cached.$2) < _cacheTtl &&
        cached.$1.streamUrl != null) {
      if (cached.$1.isPartial) {
        prewarmedStreamUrl = cached.$1.streamUrl;
        if (onStreamReady != null) onStreamReady(cached.$1.streamUrl!);
      } else {
        AppLogger.debug('FaselService', 'Full Cache hit for: $cacheKey');
        AppLogger.debug(
          'FaselService',
          'Watch Timing: source=full_cache total=${totalWatch.elapsedMilliseconds}ms url=$cacheKey',
        );
        if (onStreamReady != null) onStreamReady(cached.$1.streamUrl!);
        return cached.$1;
      }
    }

    // 3. Stream Cache Short Circuit (fresh entries only)
    final cachedStream = _freshStreamUrl(_resolvedStreamUrls, cacheKey);
    if (cachedStream != null) {
      AppLogger.debug('FaselService', 'Stream Cache hit for: $cacheKey (Short Circuiting)');
      prewarmedStreamUrl = cachedStream;
      AppLogger.debug(
        'FaselService',
        'Watch Timing: source=stream_cache total=${totalWatch.elapsedMilliseconds}ms url=$cacheKey',
      );
      if (onStreamReady != null) onStreamReady(prewarmedStreamUrl);
    }

    if (playbackIdFromUrl != null && playbackIdFromUrl.isNotEmpty) {
      final cachedByPlayback = _freshStreamUrl(
        _resolvedStreamUrlsByPlaybackId,
        playbackIdFromUrl,
      );
      if (cachedByPlayback != null) {
        prewarmedStreamUrl = prewarmedStreamUrl ?? cachedByPlayback;
        _storeStreamUrl(_resolvedStreamUrls, cacheKey, cachedByPlayback);
        AppLogger.debug(
          'FaselService',
          'Watch Timing: source=playback_id_cache total=${totalWatch.elapsedMilliseconds}ms url=$cacheKey',
        );
        if (onStreamReady != null) onStreamReady(prewarmedStreamUrl);
      }
    }

    // 4. Request deduplication
    if (_inFlightRequests.containsKey(cacheKey)) {
      AppLogger.debug('FaselService', 'Dedup: reusing in-flight request for: $cacheKey');
      AppLogger.debug(
        'FaselService',
        'Watch Timing: source=in_flight_wait total=${totalWatch.elapsedMilliseconds}ms url=$cacheKey',
      );
      final cachedNow = _freshStreamUrl(_resolvedStreamUrls, cacheKey);
      if (onStreamReady != null && cachedNow != null) {
        onStreamReady(cachedNow);
      } else if (onStreamReady != null) {
        final sharedStream = _getInFlightStreamResolution(
          cacheKey,
          playbackIdFromUrl,
        );
        if (sharedStream != null) {
          unawaited(
            sharedStream.then((url) {
              if (url != null && url.isNotEmpty) {
                onStreamReady(url);
              }
            }),
          );
        }
      }
      return _inFlightRequests[cacheKey]!.future;
    }

    final completer = Completer<WatchPageData?>();
    _inFlightRequests[cacheKey] = completer;

    try {
      final urlPlaybackId =
          playbackIdFromUrl ?? HtmlParser.extractIdFromUrl(absUrl);

      bool streamResolved = false;
      String? streamUrl = prewarmedStreamUrl;
      final htmlFetchWatch = Stopwatch();
      final speculativeWatch = Stopwatch();

      // --- Sequential Optimization: Fetch HTML first, Fallback to Playback API only if needed ---
      if (prewarmedStreamUrl != null && prewarmedStreamUrl.isNotEmpty) {
        streamResolved = true;
        streamUrl = prewarmedStreamUrl;
        if (onStreamReady != null) onStreamReady(prewarmedStreamUrl);
      }

      htmlFetchWatch.start();
      final scrapedResult = await _fastScraper.fetch(absUrl, referer: absUrl, cookieJar: cookieJar);
      htmlFetchWatch.stop();

      // Resolve the playable qualities from the mirror; the scraped result is
      // kept as the fallback when the mirror cannot be matched.
      WatchPageData? finalResult = scrapedResult == null
          ? null
          : await _mirror.applyTo(
              scrapedResult,
              seriesTitleHint: seriesTitleHint,
              subtitleHint: subtitleHint,
              isSeriesHint: isSeriesHint,
              watchUrlHint: absUrl,
              seasonHint: seasonHint,
              episodeHint: episodeHint,
            );

      // faselplus may fail its very first request (slow/CDN hiccup) while the
      // player already knows the title. Let the mirror answer on its own.
      if (finalResult == null &&
          seriesTitleHint != null &&
          seriesTitleHint.trim().isNotEmpty) {
        final mirrored = await _mirror.applyTo(
          WatchPageData(title: seriesTitleHint, subtitle: subtitleHint),
          seriesTitleHint: seriesTitleHint,
          subtitleHint: subtitleHint,
          isSeriesHint: isSeriesHint,
          watchUrlHint: absUrl,
          seasonHint: seasonHint,
          episodeHint: episodeHint,
        );
        if (mirrored.streamUrl != null && mirrored.streamUrl!.isNotEmpty) {
          finalResult = mirrored;
        }
      }

      if (finalResult != null && finalResult.streamUrl != null && finalResult.streamUrl!.isNotEmpty) {
        streamResolved = true;
        streamUrl = finalResult.streamUrl;
        if (onStreamReady != null && streamUrl != null) {
          onStreamReady(streamUrl);
        }
      }

      // Speculative API Fetch only as fallback if HTML scraper didn't resolve the stream
      if (!streamResolved && urlPlaybackId != null && urlPlaybackId.isNotEmpty) {
        AppLogger.warning('FaselService', 'HTML didn\'t resolve stream. Launching fallback API fetch for ID: $urlPlaybackId');
        speculativeWatch.start();
        streamUrl = await _resolveStreamUrl(absUrl, warmPlayer: false);
        speculativeWatch.stop();
        if (streamUrl != null && streamUrl.isNotEmpty) {
          streamResolved = true;
          if (onStreamReady != null) {
            onStreamReady(streamUrl);
          }
        }
      }

      if (finalResult != null) {
        final updatedResult = finalResult.copyWith(streamUrl: streamUrl);
        _watchPageCache.put(cacheKey, (updatedResult, DateTime.now()));
        if (streamUrl != null) {
          _storeStreamUrl(_resolvedStreamUrls, cacheKey, streamUrl);
          if (playbackIdFromUrl != null && playbackIdFromUrl.isNotEmpty) {
            _storeStreamUrl(
              _resolvedStreamUrlsByPlaybackId,
              playbackIdFromUrl,
              streamUrl,
            );
          }
        }
        AppLogger.info(
          'FaselService',
          'Watch Timing: source=html_result total=${totalWatch.elapsedMilliseconds}ms '
          'html_fetch=${htmlFetchWatch.elapsedMilliseconds}ms '
          'speculative=${speculativeWatch.elapsedMilliseconds}ms '
          'stream_resolved=$streamResolved url=$cacheKey',
        );
        completer.complete(updatedResult);
        return updatedResult;
      } else if (streamUrl != null) {
        AppLogger.info(
          'FaselService',
          'Watch Timing: source=speculative_only total=${totalWatch.elapsedMilliseconds}ms '
          'html_fetch=${htmlFetchWatch.elapsedMilliseconds}ms '
          'speculative=${speculativeWatch.elapsedMilliseconds}ms '
          'url=$cacheKey',
        );
        final fallbackData = WatchPageData(streamUrl: streamUrl, title: '');
        completer.complete(fallbackData);
        return fallbackData;
      }

      completer.complete(null);
      return null;
    } catch (e) {
      if (!completer.isCompleted) completer.completeError(e);
      rethrow;
    } finally {
      _inFlightRequests.remove(cacheKey);
    }
  }

  /// Ultra-fast startup path for the player using High-Performance Scraper.
  /// Uses dart:io HttpClient and RegEx for maximum speed (< 5ms parse).
  Future<WatchPageData?> fetchWatchStartupData(
    String watchUrl, {
    void Function(String)? onStreamReady,
    String? seriesTitleHint,
    String? subtitleHint,
    bool? isSeriesHint,
    int? seasonHint,
    int? episodeHint,
  }) async {
    final totalWatch = Stopwatch()..start();
    final absUrl = _toAbsoluteWatchUrl(watchUrl);
    
    // دعم إعادة التوجيه لروابط التفاصيل (/title/) في تهيئة المشغل السريعة
    if (absUrl.contains('/title/')) {
      final details = await fetchDetails(absUrl);
      if (details != null) {
        final uri = Uri.tryParse(absUrl);
        final episodeIdFromUrl = uri?.queryParameters['episode_id'];
        
        String? targetUrl;
        if (details.isSeries) {
          List<Episode> epsList = details.episodes;
          if (epsList.isEmpty && details.seasons.isNotEmpty) {
            final targetSeasonId = uri?.queryParameters['season_id'] ?? details.seasons.first.id;
            epsList = await fetchSeasonEpisodes(absUrl, targetSeasonId);
          }
          
          if (episodeIdFromUrl != null && episodeIdFromUrl.isNotEmpty) {
            final match = epsList.firstWhere(
              (e) => e.watchUrl.contains(episodeIdFromUrl) || HtmlParser.extractIdFromUrl(e.watchUrl) == episodeIdFromUrl,
              orElse: () => epsList.isNotEmpty ? epsList.first : Episode(title: '', watchUrl: ''),
            );
            targetUrl = match.watchUrl;
          } else {
            targetUrl = epsList.isNotEmpty ? epsList.first.watchUrl : null;
          }
        } else {
          targetUrl = details.watchUrl;
        }
        
        if (targetUrl != null && targetUrl.isNotEmpty) {
          final data = await fetchWatchStartupData(targetUrl, onStreamReady: onStreamReady);
          if (data != null) {
            return data.copyWith(
              seasons: details.seasons,
              episodes: details.episodes.isNotEmpty ? details.episodes : data.episodes,
              titlePageUrl: absUrl,
            );
          }
        }
      }
      return null;
    }

    final cacheKey = _cacheKeyForWatchUrl(absUrl);

    // 1. Cache Check
    final cached = _watchPageCache.get(cacheKey);
    if (cached != null &&
        DateTime.now().difference(cached.$2) < _cacheTtl &&
        cached.$1.streamUrl != null) {
      if (onStreamReady != null) onStreamReady(cached.$1.streamUrl!);
      AppLogger.debug(
        'FaselService',
        'Watch Timing: source=cache total=${totalWatch.elapsedMilliseconds}ms',
      );
      return cached.$1;
    }

    // 1b. Stream Cache Short Circuit (fresh entries only): hand the already
    // resolved URL to the player immediately, then keep resolving below so
    // the quality sheet still gets fresh links. A signed URL that fails to
    // open is handled by the player's own fallback chain.
    final cachedStream = _freshStreamUrl(_resolvedStreamUrls, cacheKey);
    if (cachedStream != null && onStreamReady != null) {
      onStreamReady(cachedStream);
    }

    // 2. Ultra-Fast Scrape Execution
    if (_inFlightStartupRequests.containsKey(cacheKey)) {
      return _inFlightStartupRequests[cacheKey]!.future;
    }

    final completer = Completer<WatchPageData?>();
    _inFlightStartupRequests[cacheKey] = completer;

    try {
      // The mirror (`fasel-hd.co`) is the primary stream source: faselplus.ac
      // answers `/watch/...` with a slim shell that carries no quality buttons.
      // Resolve from the mirror first and only scrape faselplus as a fallback.
      if (seriesTitleHint != null && seriesTitleHint.trim().isNotEmpty) {
        final mirrored = await _mirror.applyTo(
          WatchPageData(title: seriesTitleHint, subtitle: subtitleHint),
          seriesTitleHint: seriesTitleHint,
          subtitleHint: subtitleHint,
          isSeriesHint: isSeriesHint,
          watchUrlHint: absUrl,
          seasonHint: seasonHint,
          episodeHint: episodeHint,
        );
        if (mirrored.streamUrl != null && mirrored.streamUrl!.isNotEmpty) {
          if (onStreamReady != null) onStreamReady(mirrored.streamUrl!);
          AppLogger.info(
            'FaselService',
            'Watch Timing: source=mirror total=${totalWatch.elapsedMilliseconds}ms url=$cacheKey',
          );
          completer.complete(mirrored);
          return mirrored;
        }
      }

      var result = await _fastScraper.fetch(
        absUrl,
        referer: absUrl,
        cookieJar: cookieJar,
      );

      // faselplus gave a stream: let the mirror try to upgrade it to qualities.
      if (result != null) {
        result = await _mirror.applyTo(
          result,
          seriesTitleHint: seriesTitleHint,
          subtitleHint: subtitleHint,
          isSeriesHint: isSeriesHint,
          watchUrlHint: absUrl,
          seasonHint: seasonHint,
          episodeHint: episodeHint,
        );
      } else if (seriesTitleHint != null && seriesTitleHint.trim().isNotEmpty) {
        // faselplus was slow/blocked on the very first request, but the player
        // already knows what this is about. The mirror host can resolve the
        // stream without any faselplus metadata, so do not fail the open —
        // otherwise the first tap shows "no stream" while a retry succeeds.
        final mirrored = await _mirror.applyTo(
          WatchPageData(title: seriesTitleHint, subtitle: subtitleHint),
          seriesTitleHint: seriesTitleHint,
          subtitleHint: subtitleHint,
          isSeriesHint: isSeriesHint,
          watchUrlHint: absUrl,
          seasonHint: seasonHint,
          episodeHint: episodeHint,
        );
        if (mirrored.streamUrl != null && mirrored.streamUrl!.isNotEmpty) {
          AppLogger.info(
            'FaselService',
            'Startup: faselplus returned nothing, stream resolved from mirror',
          );
          result = mirrored;
        }
      }

      if (result != null) {
        if (result.streamUrl != null && onStreamReady != null) {
          onStreamReady(result.streamUrl!);
        }

        _watchPageCache.put(cacheKey, (result, DateTime.now()));
        if (result.streamUrl != null) {
          _storeStreamUrl(_resolvedStreamUrls, cacheKey, result.streamUrl!);
          if (result.playbackId != null) {
            _storeStreamUrl(
              _resolvedStreamUrlsByPlaybackId,
              result.playbackId!,
              result.streamUrl!,
            );
          }
        }
      }

      AppLogger.debug(
        'FaselService',
        'Watch Timing: source=fast_scraper total=${totalWatch.elapsedMilliseconds}ms url=$cacheKey',
      );
      completer.complete(result);
      return result;
    } catch (e, stack) {
      AppLogger.error('FaselService', 'FastScraper: Fallback to legacy path due to error', e, stack);
      completer.complete(null);
      return null;
    } finally {
      _inFlightStartupRequests.remove(cacheKey);
    }
  }

  String _toAbsoluteWatchUrl(String watchUrl) {
    return watchUrl.startsWith('http')
        ? watchUrl
        : '${BaseService.baseUrl}${watchUrl.startsWith('/') ? '' : '/'}$watchUrl';
  }

  String _cacheKeyForWatchUrl(String watchUrl) {
    final trimmed = _toAbsoluteWatchUrl(watchUrl).trim();
    final hashIndex = trimmed.indexOf('#');
    final withoutFragment = hashIndex >= 0
        ? trimmed.substring(0, hashIndex)
        : trimmed;
    final uri = Uri.tryParse(withoutFragment);
    if (uri == null) return withoutFragment;
    return uri.toString();
  }

  String _streamLookupKey(String cacheKey, String? playbackId) {
    if (playbackId != null && playbackId.isNotEmpty) {
      return 'playback:$playbackId';
    }
    return 'watch:$cacheKey';
  }

  Future<String?>? _getInFlightStreamResolution(
    String cacheKey,
    String? playbackId,
  ) {
    return _inFlightStreamResolutions[_streamLookupKey(cacheKey, playbackId)];
  }

  Future<String?> _resolveStreamUrl(
    String watchUrl, {
    bool warmPlayer = true,
  }) async {
    final absUrl = _toAbsoluteWatchUrl(watchUrl);
    final cacheKey = _cacheKeyForWatchUrl(absUrl);
    final playbackId = Uri.tryParse(absUrl)?.queryParameters['playback'];

    final cachedByWatch = _freshStreamUrl(_resolvedStreamUrls, cacheKey);
    if (cachedByWatch != null) {
      return cachedByWatch;
    }

    if (playbackId != null && playbackId.isNotEmpty) {
      final cachedByPlayback = _freshStreamUrl(
        _resolvedStreamUrlsByPlaybackId,
        playbackId,
      );
      if (cachedByPlayback != null) {
        _storeStreamUrl(_resolvedStreamUrls, cacheKey, cachedByPlayback);
        return cachedByPlayback;
      }
    }

    final requestKey = _streamLookupKey(cacheKey, playbackId);
    final existing = _inFlightStreamResolutions[requestKey];
    if (existing != null) {
      final shared = await existing;
      if (shared != null && shared.isNotEmpty) {
        _storeStreamUrl(_resolvedStreamUrls, cacheKey, shared);
        if (playbackId != null && playbackId.isNotEmpty) {
          _storeStreamUrl(_resolvedStreamUrlsByPlaybackId, playbackId, shared);
        }
      }
      return shared;
    }

    final requestId = playbackId ?? HtmlParser.extractIdFromUrl(absUrl);
    if (requestId == null || requestId.isEmpty) {
      return null;
    }

    final future = _trySpeculativePlaybackApi(requestId, absUrl)
        .then((url) {
          if (url != null && url.isNotEmpty) {
            _storeStreamUrl(_resolvedStreamUrls, cacheKey, url);
            if (playbackId != null && playbackId.isNotEmpty) {
              _storeStreamUrl(_resolvedStreamUrlsByPlaybackId, playbackId, url);
            }
            // No player warm-up needed: video_player fetches the playlist on open.
          }
          return url;
        })
        .whenComplete(() {
          _inFlightStreamResolutions.remove(requestKey);
        });

    _inFlightStreamResolutions[requestKey] = future;
    return await future;
  }

  /// Attempts to get a stream URL directly from the playback API.
  Future<String?> _trySpeculativePlaybackApi(String id, String referer) async {
    String? extractStream(dynamic data) {
      if (data is Map) {
        final url = data['response']?.toString() ?? data['url']?.toString();
        if (url != null && url.isNotEmpty) return url;
      } else if (data is String &&
          (data.contains('.m3u8') || data.contains('.mp4'))) {
        return data;
      }
      return null;
    }

    Future<String?> callPlayback(Map<String, dynamic> payload) async {
      final response = await dio.post(
        '/api/playback',
        data: payload,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: {
            'X-Requested-With': 'XMLHttpRequest',
            'Accept': '*/*',
            'Referer': referer,
          },
        ),
      );

      if (response.statusCode == 200) {
        return extractStream(response.data);
      }
      return null;
    }

    try {
      final uri = Uri.tryParse(referer);
      final episodeId = uri?.queryParameters['episode_id'];
      final seasonId = uri?.queryParameters['season_id'];

      final attempts = <Future<String?>>[];

      if (episodeId != null && episodeId.isNotEmpty) {
        attempts.add(
          callPlayback({
            'playback': id,
            'episode_id': episodeId,
            if (seasonId != null && seasonId.isNotEmpty) 'season_id': seasonId,
          }).timeout(const Duration(seconds: 3), onTimeout: () => null),
        );
        attempts.add(
          callPlayback({
            'playback_id': id,
            'episode_id': episodeId,
            if (seasonId != null && seasonId.isNotEmpty) 'season_id': seasonId,
          }).timeout(const Duration(seconds: 3), onTimeout: () => null),
        );
      } else {
        attempts.add(
          callPlayback({
            'playback': id,
          }).timeout(const Duration(seconds: 3), onTimeout: () => null),
        );
        attempts.add(
          callPlayback({
            'playback_id': id,
          }).timeout(const Duration(seconds: 3), onTimeout: () => null),
        );
      }

      final completer = Completer<String?>();
      var pending = attempts.length;

      for (final future in attempts) {
        future
            .then((url) {
              if (!completer.isCompleted && url != null && url.isNotEmpty) {
                completer.complete(url);
                return;
              }
              pending--;
              if (pending == 0 && !completer.isCompleted) {
                completer.complete(null);
              }
            })
            .catchError((_) {
              pending--;
              if (pending == 0 && !completer.isCompleted) {
                completer.complete(null);
              }
            });
      }

      return await completer.future;
    } catch (_) {
      // Fail silently for speculative path
    }
    return null;
  }

  /// Fire-and-forget prefetch for likely next watches.
  /// Keeps background work light by warming only the direct stream/controller.
  void prefetchWatchPageData(String watchUrl) {
    final cacheKey = _cacheKeyForWatchUrl(watchUrl);
    final cached = _watchPageCache.peek(cacheKey);
    if (cached != null &&
        DateTime.now().difference(cached.$2) < _cacheTtl &&
        cached.$1.streamUrl != null) {
      return;
    }
    prefetchStreamOnly(cacheKey);
  }

  /// Fire-and-forget lightweight prefetch.
  /// Resolves only the direct stream URL & warms the player without fetching
  /// full watch-page metadata.
  /// Warms the stream for [watchUrl] in the background.
  ///
  /// The hints are what make this useful: without a title the mirror path is
  /// skipped and the faselplus shell page yields nothing, so the old call warmed
  /// an empty cache. Passing them lets the mirror resolve — and store — the
  /// quality URLs before the user taps play.
  void prefetchStreamOnly(
    String watchUrl, {
    String? seriesTitleHint,
    String? subtitleHint,
    bool? isSeriesHint,
    int? seasonHint,
    int? episodeHint,
  }) {
    final absUrl = _toAbsoluteWatchUrl(watchUrl);
    final cacheKey = _cacheKeyForWatchUrl(absUrl);
    if (_freshStreamUrl(_resolvedStreamUrls, cacheKey) != null) return;

    final playbackId = Uri.tryParse(absUrl)?.queryParameters['playback'];

    if (playbackId != null && playbackId.isNotEmpty) {
      final cached = _freshStreamUrl(_resolvedStreamUrlsByPlaybackId, playbackId);
      if (cached != null) {
        _storeStreamUrl(_resolvedStreamUrls, cacheKey, cached);
        return;
      }
    }

    fetchWatchStartupData(
      absUrl,
      seriesTitleHint: seriesTitleHint,
      subtitleHint: subtitleHint,
      isSeriesHint: isSeriesHint,
      seasonHint: seasonHint,
      episodeHint: episodeHint,
    ).then((data) {
      if (data != null && data.streamUrl != null) {
        AppLogger.debug(
          'FaselService',
          'WATCH_PREFETCH: warmed $cacheKey',
        );
      }
    }).catchError((_) {
      // Ignore prefetch failures.
    });
  }

  String? getResolvedStreamUrl(String watchUrl) {
    return _freshStreamUrl(_resolvedStreamUrls, _cacheKeyForWatchUrl(watchUrl));
  }

  /// Invalidate cached watch data for a specific URL.
  void invalidateWatchPageCache(String watchUrl) {
    final cacheKey = _cacheKeyForWatchUrl(watchUrl);
    _watchPageCache.remove(cacheKey);
    _resolvedStreamUrls.remove(cacheKey);
    _inFlightRequests.remove(cacheKey);
    // Without this, a pending startup fetch keeps its future alive and the
    // player's retry silently joins the run that already failed.
    _inFlightStartupRequests.remove(cacheKey);
    final absUrl = _toAbsoluteWatchUrl(watchUrl);
    final playbackId = Uri.tryParse(absUrl)?.queryParameters['playback'];
    if (playbackId != null && playbackId.isNotEmpty) {
      _resolvedStreamUrlsByPlaybackId.remove(playbackId);
      _inFlightStreamResolutions.remove(_streamLookupKey(cacheKey, playbackId));
    } else {
      _inFlightStreamResolutions.remove(_streamLookupKey(cacheKey, null));
    }
  }
}
