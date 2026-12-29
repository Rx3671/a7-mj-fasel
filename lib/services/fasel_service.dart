import 'dart:async';
import 'package:dio/dio.dart';
import 'package:fasel_plus/core/utils/api_cache.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/models/watch_data.dart';
import 'package:fasel_plus/core/utils/html_parser.dart';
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
import 'package:fasel_plus/services/title_watch_redirect_resolver.dart';
import 'package:fasel_plus/services/shooflive_service.dart';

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
  final ShoofliveService shooflive = ShoofliveService();

  /// Stream source: the FaselHD mirror serves the actual HLS qualities while
  /// faselplus.ac keeps providing metadata (posters, titles, history).
  final MirrorStreamService _mirror = MirrorStreamService();

  // Request deduplication: prevent simultaneous fetches for same URL
  final Map<String, Completer<WatchPageData?>> _inFlightRequests = {};
  final Map<String, Completer<WatchPageData?>> _inFlightStartupRequests = {};
  final Map<String, Future<String?>> _inFlightStreamResolutions = {};

  UserProfile? get currentProfile => auth.currentProfile;

  /// Starts per-source destination checks once at application launch. Each
  /// resolver keeps its persisted verified origin available while rechecking.
  Future<void> initializeSourceOrigins() async {
    await Future.wait([
      _mirror.initializeSourceOrigin(),
      shooflive.initializeSourceOrigin(),
    ]);
  }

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
  void invalidateCataloguePage(String page) {
    ApiCache.instance.invalidatePrefix('page|$page|');
  }

  Future<List<SliderSection>> fetchHomeData() => home.fetchHomeData();
  Future<List<FeaturedContent>> fetchHomeFeaturedContent() =>
      home.fetchHomeFeaturedContent();
  Future<List<FeaturedContent>> fetchShoofliveHomeFeaturedContent() =>
      shooflive.fetchHomeFeaturedContent();
  Future<List<Movie>> search(
    String query, {
    String type = 'all',
    int page = 1,
  }) => home.search(query, type: type, page: page);
  Future<List<Movie>> searchShooflive(String query, {int page = 1}) =>
      shooflive.search(query, page: page);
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
  Future<List<Movie>> fetchTurkishSeries({int page = 1}) =>
      shooflive.fetchTurkishSeries(page: page);

  Future<List<Movie>> fetchSeriesCategory(
    ShoofliveSeriesCategory category, {
    int page = 1,
  }) => shooflive.fetchSeriesCategory(category, page: page);

  void invalidateSeriesCategoryCache({ShoofliveSeriesCategory? category}) =>
      shooflive.invalidateSeriesCategoryCache(category: category);

  Future<ContentDetails?> fetchDetails(String url, {String? sourceCategory}) {
    final uri = Uri.tryParse(url);
    if (uri != null && ShoofliveService.isShoofliveUrl(uri)) {
      return shooflive.fetchSeriesDetails(
        uri.toString(),
        sourceCategory: sourceCategory,
      );
    }
    return content.fetchDetails(url);
  }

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

      AppLogger.info(
        'FaselService',
        'Save Watch History Status: ${response.statusCode}',
      );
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

  Future<
    ({
      String? watchUrl,
      String? subtitleHint,
      int? seasonNumber,
      int? episodeNumber,
    })?
  >
  _resolveTitleWatchRedirect({
    required String titleUrl,
    required ContentDetails details,
    bool? isSeriesHint,
    int? seasonHint,
    int? episodeHint,
  }) async {
    if (!details.isSeries && isSeriesHint != true) {
      return (
        watchUrl: details.watchUrl,
        subtitleHint: null,
        seasonNumber: null,
        episodeNumber: null,
      );
    }

    final titleUri = Uri.tryParse(titleUrl);
    if (titleUri == null) return null;

    final requestedSeasonId = TitleWatchRedirectResolver.requestedSeasonId(
      titleUri,
    );
    final requestedEpisodeId = TitleWatchRedirectResolver.requestedEpisodeId(
      titleUri,
    );
    final seasonId = TitleWatchRedirectResolver.seasonIdFor(
      seasons: details.seasons,
      titleUri: titleUri,
      seasonHint: seasonHint,
    );
    if (seasonHint != null && requestedSeasonId == null && seasonId == null) {
      return null;
    }

    var episodes = details.episodes;
    final fetchedSeasonIds = <String>{};
    String? selectedSeasonId;
    final shouldFetchSeason =
        requestedSeasonId != null || seasonHint != null || episodes.isEmpty;
    if (shouldFetchSeason) {
      if (seasonId == null) return null;
      episodes = await fetchSeasonEpisodes(titleUrl, seasonId);
      fetchedSeasonIds.add(seasonId);
      selectedSeasonId = seasonId;
    }

    var selectedEpisode = TitleWatchRedirectResolver.selectEpisode(
      episodes: episodes,
      requestedEpisodeId: requestedEpisodeId,
      episodeHint: episodeHint,
    );

    // A title page may expose only one season's episodes. If the exact provider
    // episode ID was not in that list and no season was requested, inspect the
    // remaining known seasons rather than substituting the first episode.
    if (selectedEpisode == null &&
        requestedSeasonId == null &&
        seasonHint == null &&
        (requestedEpisodeId != null || episodeHint != null)) {
      for (final season in details.seasons) {
        if (!fetchedSeasonIds.add(season.id)) continue;
        final seasonEpisodes = await fetchSeasonEpisodes(titleUrl, season.id);
        final candidate = TitleWatchRedirectResolver.selectEpisode(
          episodes: seasonEpisodes,
          requestedEpisodeId: requestedEpisodeId,
          episodeHint: episodeHint,
        );
        if (candidate != null) {
          selectedEpisode = candidate;
          selectedSeasonId = season.id;
          break;
        }
      }
    }

    if (selectedEpisode == null) return null;
    selectedSeasonId ??= TitleWatchRedirectResolver.seasonIdFromWatchUrl(
      selectedEpisode.watchUrl,
    );
    return (
      watchUrl: selectedEpisode.watchUrl,
      subtitleHint: selectedEpisode.title,
      seasonNumber:
          TitleWatchRedirectResolver.seasonNumberForId(
            details.seasons,
            selectedSeasonId,
          ) ??
          seasonHint,
      episodeNumber:
          TitleWatchRedirectResolver.episodeNumberFromTitle(
            selectedEpisode.title,
          ) ??
          episodeHint,
    );
  }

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
        final redirect = await _resolveTitleWatchRedirect(
          titleUrl: absUrl,
          details: details,
          isSeriesHint: isSeriesHint,
          seasonHint: seasonHint,
          episodeHint: episodeHint,
        );
        final targetUrl = redirect?.watchUrl;
        if (targetUrl != null && targetUrl.isNotEmpty) {
          final data = await fetchWatchPageData(
            targetUrl,
            onStreamReady: onStreamReady,
            seriesTitleHint: seriesTitleHint ?? details.title,
            subtitleHint: subtitleHint ?? redirect?.subtitleHint,
            isSeriesHint: isSeriesHint ?? details.isSeries,
            seasonHint: seasonHint ?? redirect?.seasonNumber,
            episodeHint: episodeHint ?? redirect?.episodeNumber,
          );
          if (data != null) {
            return data.copyWith(
              seasons: details.seasons,
              episodes: details.episodes.isNotEmpty
                  ? details.episodes
                  : data.episodes,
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
    // 4. Request deduplication
    if (_inFlightRequests.containsKey(cacheKey)) {
      AppLogger.debug(
        'FaselService',
        'Dedup: reusing in-flight request for: $cacheKey',
      );
      AppLogger.debug(
        'FaselService',
        'Watch Timing: source=in_flight_wait total=${totalWatch.elapsedMilliseconds}ms url=$cacheKey',
      );
      if (onStreamReady != null) {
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
      String? streamUrl;
      final htmlFetchWatch = Stopwatch();
      final speculativeWatch = Stopwatch();

      htmlFetchWatch.start();
      final scrapedResult = await _fastScraper.fetch(
        absUrl,
        referer: absUrl,
        cookieJar: cookieJar,
      );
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
          WatchPageData(
            title: seriesTitleHint,
            subtitle: subtitleHint,
            isPartial: true,
          ),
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

      if (finalResult != null &&
          finalResult.streamUrl != null &&
          finalResult.streamUrl!.isNotEmpty) {
        streamResolved = true;
        streamUrl = finalResult.streamUrl;
        if (onStreamReady != null && streamUrl != null) {
          onStreamReady(streamUrl);
        }
      }

      // Speculative API Fetch only as fallback if HTML scraper didn't resolve the stream
      if (!streamResolved &&
          urlPlaybackId != null &&
          urlPlaybackId.isNotEmpty) {
        AppLogger.warning(
          'FaselService',
          'HTML didn\'t resolve stream. Launching fallback API fetch for ID: $urlPlaybackId',
        );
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
        final redirect = await _resolveTitleWatchRedirect(
          titleUrl: absUrl,
          details: details,
          isSeriesHint: isSeriesHint,
          seasonHint: seasonHint,
          episodeHint: episodeHint,
        );
        final targetUrl = redirect?.watchUrl;
        if (targetUrl != null && targetUrl.isNotEmpty) {
          final data = await fetchWatchStartupData(
            targetUrl,
            onStreamReady: onStreamReady,
            seriesTitleHint: seriesTitleHint ?? details.title,
            subtitleHint: subtitleHint ?? redirect?.subtitleHint,
            isSeriesHint: isSeriesHint ?? details.isSeries,
            seasonHint: seasonHint ?? redirect?.seasonNumber,
            episodeHint: episodeHint ?? redirect?.episodeNumber,
          );
          if (data != null) {
            return data.copyWith(
              seasons: details.seasons,
              episodes: details.episodes.isNotEmpty
                  ? details.episodes
                  : data.episodes,
              titlePageUrl: absUrl,
            );
          }
        }
      }
      return null;
    }

    final cacheKey = _cacheKeyForWatchUrl(absUrl);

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
          WatchPageData(
            title: seriesTitleHint,
            subtitle: subtitleHint,
            isPartial: true,
          ),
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
          WatchPageData(
            title: seriesTitleHint,
            subtitle: subtitleHint,
            isPartial: true,
          ),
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
      }

      AppLogger.debug(
        'FaselService',
        'Watch Timing: source=fast_scraper total=${totalWatch.elapsedMilliseconds}ms url=$cacheKey',
      );
      completer.complete(result);
      return result;
    } catch (e, stack) {
      AppLogger.error(
        'FaselService',
        'FastScraper: Fallback to legacy path due to error',
        e,
        stack,
      );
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

    final requestKey = _streamLookupKey(cacheKey, playbackId);
    final existing = _inFlightStreamResolutions[requestKey];
    if (existing != null) return existing;

    final requestId = playbackId ?? HtmlParser.extractIdFromUrl(absUrl);
    if (requestId == null || requestId.isEmpty) {
      return null;
    }

    final future = _trySpeculativePlaybackApi(requestId, absUrl).whenComplete(
      () {
        _inFlightStreamResolutions.remove(requestKey);
      },
    );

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

  /// Headers the native player must send for a stream it is opening.
  ///
  Future<Map<String, String>> streamRequestHeaders(
    Uri page, {
    String? referer,
  }) => _mirror.streamRequestHeaders(page, referer: referer);

  /// Season view counts from the FaselHD mirror, keyed by season number.
  Future<Map<int, int>> fetchMirrorSeasonViewCounts(String title) =>
      _mirror.fetchSeasonViewCounts(title);

  /// Fresh signature for one item, without the search/series/episode chain.
  ///
  /// The signature inside a stream URL carries the client IP and dies after six
  /// hours, and `CoreMediaErrorDomain -12660` (`403`) is what the CDN answers to
  /// either. Re-running the whole chain stops at whatever index entry is still
  /// cached, so it can hand back a link from an earlier resolution; the page
  /// the link was minted on is the one thing that must be asked again.
  Future<WatchPageData?> renewStreamData({
    required String watchUrl,
    String? title,
    String? subtitle,
    bool? isSeriesHint,
    int? seasonHint,
    int? episodeHint,
  }) async {
    final absUrl = _toAbsoluteWatchUrl(watchUrl);
    final quality = await _mirror.renewQualities(
      title: title ?? '',
      subtitle: subtitle,
      isSeries: isSeriesHint ?? false,
      watchUrlHint: absUrl,
      seasonHint: seasonHint,
      episodeHint: episodeHint,
    );
    if (quality == null || quality.isEmpty) return null;
    final url =
        quality['auto'] ??
        quality['تلقائي'] ??
        quality.values.where((value) => value.isNotEmpty).firstOrNull;
    if (url == null || url.isEmpty) return null;
    // Premium auto may be rewritten after the mint registry recorded the
    // original master. Resolve provenance through that registered URL first.
    final playerPage = await _mirror.mintPageFor(
      quality['_official_master'] ?? url,
    );
    return WatchPageData(
      title: title ?? '',
      subtitle: subtitle,
      streamUrl: url,
      qualities: quality,
      streamReferer: playerPage,
    );
  }

  /// Invalidate cached watch data for a specific URL.
  void invalidateWatchPageCache(String watchUrl) {
    final cacheKey = _cacheKeyForWatchUrl(watchUrl);
    _inFlightRequests.remove(cacheKey);
    // Without this, a pending startup fetch keeps its future alive and the
    // player's retry silently joins the run that already failed.
    _inFlightStartupRequests.remove(cacheKey);
    final absUrl = _toAbsoluteWatchUrl(watchUrl);
    final playbackId = Uri.tryParse(absUrl)?.queryParameters['playback'];
    if (playbackId != null && playbackId.isNotEmpty) {
      _inFlightStreamResolutions.remove(_streamLookupKey(cacheKey, playbackId));
    } else {
      _inFlightStreamResolutions.remove(_streamLookupKey(cacheKey, null));
    }
  }
}
