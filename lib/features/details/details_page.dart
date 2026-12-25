import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';
import 'package:fasel_plus/core/navigation/route_observer.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:fasel_plus/services/streaming_access.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/features/player/video_player_page.dart';
import 'package:fasel_plus/features/player/shooflive_player_page.dart';

import 'package:video_player/video_player.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/landscape_poster_art.dart';
import 'package:fasel_plus/core/widgets/responsive_widgets.dart';
import 'first_episode_selection.dart';
import 'widgets/episodes_section.dart';
import 'package:fasel_plus/core/widgets/related_content.dart';
import 'widgets/cast_section.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/core/widgets/premium_watch_button.dart';

class ContentDetailsPage extends StatefulWidget {
  final FaselService service;
  final Movie movie;
  final UserProfile? profile;
  final bool enableAutoScroll;

  const ContentDetailsPage({
    super.key,
    required this.service,
    required this.movie,
    this.profile,
    this.enableAutoScroll = false,
  });

  @override
  State<ContentDetailsPage> createState() => _ContentDetailsPageState();
}

class _ContentDetailsPageState extends State<ContentDetailsPage>
    with RouteAware {
  ContentDetails? _details;
  bool _isLoading = true;
  int _selectedTabIndex = 0;

  // Trailer Video State
  VideoPlayerController? _videoController;
  bool _isTrailerLoaded = false;
  bool _isMuted = true;

  // Stale async guards
  int _detailsLoadId = 0;

  // Auto-navigation for continue watching
  String? _initialSeasonId;
  String? _highlightEpisodeUrl;

  /// Newest local resume point for this title, used to turn the watch button
  /// into «أكمل الحلقة» and resume the exact episode and second.
  ResumeEntry? _resumeEntry;

  /// Completed episodes/films for this title, used for the gold check on the
  /// episode row and the «تمت المشاهدة» state.
  List<ResumeEntry> _finishedEntries = const [];

  @override
  void initState() {
    super.initState();
    _loadDetails();
    _loadResumeEntry();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) {
      routeObserver.subscribe(this, route);
    }
  }

  /// Fired when any screen is pushed on top of this one — the player, its
  /// waiting screen, a sheet. This is the reliable place to kill the backdrop
  /// trailer, independent of which button triggered navigation.
  @override
  void didPushNext() {
    _stopTrailer();
  }

  /// Returning from the player refreshes the resume point, so the button and its
  /// episode stay in sync with what was just watched.
  @override
  void didPopNext() {
    _loadResumeEntry();
  }

  Future<void> _loadResumeEntry() async {
    try {
      final entries = await ResumeStore.all();
      final finished = await ResumeStore.finished();
      if (!mounted) return;
      final title = _normalizedTitle(_details?.title ?? widget.movie.title);
      final isSeries = _details?.isSeries ?? false;
      ResumeEntry? match;
      for (final entry in entries) {
        if (entry.isSeries != isSeries) continue;
        if (_normalizedTitle(entry.title) != title) continue;
        if (isSeries && entry.episode == null) continue;
        match = entry;
        break;
      }
      final finishedForTitle = finished
          .where((entry) {
            if (entry.isSeries != isSeries) return false;
            if (_normalizedTitle(entry.title) != title) return false;
            if (isSeries && entry.episode == null) return false;
            return true;
          })
          .toList(growable: false);
      if (!mounted) return;
      setState(() {
        _resumeEntry = match;
        _finishedEntries = finishedForTitle;
        // Keep the episode list on the season the viewer is resuming and mark
        // the exact episode.
        final details = _details;
        if (match != null &&
            details != null &&
            details.isSeries &&
            match.season != null) {
          for (var i = 0; i < details.seasons.length; i++) {
            final season = details.seasons[i];
            if (MirrorStreamService.seasonNumberForLabel(season.name, i) ==
                match.season) {
              _initialSeasonId = season.id;
              if (match.watchUrl != null) {
                _highlightEpisodeUrl = match.watchUrl;
              }
              break;
            }
          }
        }
      });
    } catch (_) {
      // Resume metadata is an enhancement; the page still works without it.
    }
  }

  static String _normalizedTitle(String value) {
    // Stored resume titles may still carry the season/episode suffix and the
    // type prefix; compare only the work's name so older entries match too.
    var title = MirrorStreamService.searchTitleFrom(value);
    title = title.replaceFirst(
      RegExp(
        r'^(مسلسل|فيلم|مسلسلة|برنامج|انمي|أنمي|movie|series)\s+',
        caseSensitive: false,
      ),
      '',
    );
    return title.toLowerCase().replaceAll(RegExp(r'[\s\-:–—]+'), ' ').trim();
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    _videoController?.dispose();
    super.dispose();
  }

  void _loadDetails() async {
    final currentLoadId = ++_detailsLoadId;
    setState(() {
      _isLoading = true;
    });
    try {
      final details = await widget.service.fetchDetails(
        widget.movie.contentUrl,
      );
      if (currentLoadId != _detailsLoadId || !mounted) return;
      setState(() {
        _details = details;
        _isLoading = false;
      });

      // Resume metadata depends on the content type, which is only known now.
      _loadResumeEntry();

      // Auto-select season/episode for continue watching navigation
      if (details != null && details.isSeries) {
        _resolveInitialSeasonAndEpisode(details);
      }

      // Load Trailer if available
      if (details?.trailerId != null) {
        _initializeTrailer(details!.trailerId!, currentLoadId);
      }

      if (details != null) {}
    } catch (e) {
      debugPrint('Error loading details: $e');
      if (currentLoadId != _detailsLoadId || !mounted) return;
      setState(() {
        _details = null;
        _isLoading = false;
      });
    }
  }

  /// Extract season/episode info from movie data for auto-navigation
  void _resolveInitialSeasonAndEpisode(ContentDetails details) {
    if (details.episodes.isEmpty && details.seasons.isEmpty) return;

    // We still restrict some season auto-selection to enableAutoScroll to avoid unexpected jumps
    final allowSeasonJump =
        widget.enableAutoScroll && details.seasons.isNotEmpty;

    // 1. Try URL parameters first (most accurate)
    final urlToParse = widget.movie.contentUrl.startsWith('http')
        ? widget.movie.contentUrl
        : 'https://faselhd.top${widget.movie.contentUrl}';
    final uri = Uri.tryParse(urlToParse);
    final seasonIdFromUrl = uri?.queryParameters['season_id'];
    final episodeIdFromUrl = uri?.queryParameters['episode_id'];

    if (seasonIdFromUrl != null) {
      if (allowSeasonJump &&
          details.seasons.any((s) => s.id == seasonIdFromUrl)) {
        setState(() => _initialSeasonId = seasonIdFromUrl);
      }
      if (episodeIdFromUrl != null) {
        setState(() => _highlightEpisodeUrl = '/watch/$episodeIdFromUrl');
        return;
      }
    }

    // 2. Try Title-based season detection
    final seasonMatch = RegExp(
      r'الموسم\s*(\d+)',
    ).firstMatch(widget.movie.title);
    final seasonNumber = seasonMatch != null
        ? int.tryParse(seasonMatch.group(1)!)
        : null;

    if (seasonNumber != null && details.seasons.isNotEmpty) {
      String? matchedId;
      for (final s in details.seasons) {
        if (s.name.contains('$seasonNumber')) {
          matchedId = s.id;
          break;
        }
      }
      // Index fallback
      if (matchedId == null &&
          seasonNumber > 0 &&
          seasonNumber <= details.seasons.length) {
        matchedId = details.seasons[seasonNumber - 1].id;
      }

      if (matchedId != null) {
        if (allowSeasonJump) setState(() => _initialSeasonId = matchedId);
        setState(() => _highlightEpisodeUrl = widget.movie.contentUrl);
        return;
      }
    }

    // 3. Absolute Fallback: Highlighter target should usually be the current movie URL
    if (_highlightEpisodeUrl == null) {
      setState(() => _highlightEpisodeUrl = widget.movie.contentUrl);
    }
  }

  Future<void> _initializeTrailer(String trailerId, int loadId) async {
    try {
      // Trailer previews are network streams too: do not resolve or start one
      // until the same server-side email subscription check used by playback
      // has returned an active subscription. Unavailable is denied as well.
      final access = StreamingAccess();
      late final StreamingAccessResult permission;
      try {
        permission = await access.check();
      } finally {
        access.close();
      }
      if (!permission.isAllowed || loadId != _detailsLoadId || !mounted) return;

      final trailerUrl = await widget.service.fetchTrailerUrl(trailerId);
      if (loadId != _detailsLoadId || !mounted) return;
      if (trailerUrl == null) return;

      final controller = VideoPlayerController.networkUrl(
        Uri.parse(trailerUrl),
      );
      _videoController = controller;

      await controller.initialize().timeout(const Duration(seconds: 10));
      if (loadId != _detailsLoadId || !mounted) {
        controller.dispose();
        return;
      }

      controller.setLooping(true);
      controller.setVolume(0);
      controller.play();
      if (mounted) {
        setState(() => _isTrailerLoaded = true);
      }
    } on TimeoutException {
      debugPrint('Trailer initialization timed out');
    } catch (e) {
      debugPrint('Error initializing trailer: $e');
    }
  }

  void _toggleMute() {
    if (_videoController == null) return;
    setState(() {
      _isMuted = !_isMuted;
      _videoController!.setVolume(_isMuted ? 0 : 1.0);
    });
  }

  /// Stops and releases the background trailer.
  ///
  /// Pausing alone was not enough: the page stays alive under the player and
  /// under the player's waiting screen, and a paused controller still holds the
  /// decoder. Disposing it guarantees the artwork and its audio are gone; the
  /// hero falls back to the still poster.
  void _stopTrailer() {
    final controller = _videoController;
    _videoController = null;
    if (mounted) {
      setState(() => _isTrailerLoaded = false);
    } else {
      _isTrailerLoaded = false;
    }
    if (controller == null) return;
    try {
      if (controller.value.isPlaying) controller.pause();
      controller.setVolume(0);
    } catch (_) {
      // Already disposed.
    }
    // Dispose on the next tick so a widget still holding it can finish painting.
    Future.microtask(() {
      try {
        controller.dispose();
      } catch (_) {
        // Already disposed.
      }
    });
  }

  void _openWatchLink(
    String url, {
    String? subtitle,
    int? season,
    int? episode,
    List<Episode> seasonEpisodes = const [],
  }) {
    _stopTrailer();
    final uri = Uri.tryParse(url);
    final markers = MirrorStreamService.parseEpisodeMarkers(
      '${subtitle ?? ''} ${Uri.decodeFull(url).replaceAll(RegExp(r'[-–_]'), ' ')}',
    );
    if (_details?.source == ContentSource.shooflive ||
        widget.movie.source == ContentSource.shooflive ||
        (uri != null && ShoofliveService.isShoofliveUrl(uri))) {
      Navigator.push(
        context,
        CupertinoPageRoute(
          builder: (_) => ShooflivePlayerPage(
            service: widget.service,
            episodeUrl: url,
            title: _details?.title ?? widget.movie.title,
            episodeTitle: subtitle ?? 'الحلقة',
            posterUrl: _details?.imageUrl ?? widget.movie.imageUrl,
            season: season ?? markers.season,
            episode: episode ?? markers.episode,
            seasonEpisodes: seasonEpisodes,
          ),
        ),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => VideoPlayerPage(
          service: widget.service,
          watchUrl: url,
          title: _details?.title ?? widget.movie.title,
          subtitle: subtitle,
          posterUrl: _details?.imageUrl ?? widget.movie.imageUrl,
          dataType: _details?.isSeries == true ? 'series' : 'movie',
          season: season ?? markers.season,
          episode: episode ?? markers.episode,
          seasonEpisodes: seasonEpisodes,
        ),
      ),
    );
  }

  Future<void> _playFirstEpisode() async {
    if (_details == null) return;
    if (_details!.seasons.isEmpty) {
      final episodes = _details!.episodes;
      if (episodes.isNotEmpty) {
        _openWatchLink(
          episodes.first.watchUrl,
          subtitle: episodes.first.title,
          seasonEpisodes: episodes,
        );
      }
      return;
    }

    final firstSeason = _details!.seasons.first;

    try {
      final episodes = await widget.service.fetchSeasonEpisodes(
        widget.movie.contentUrl,
        firstSeason.id,
      );

      final selection = firstEpisodeSelection(
        seasons: _details!.seasons,
        episodes: episodes,
      );
      if (selection != null) {
        _openWatchLink(
          selection.episode.watchUrl,
          subtitle: selection.episode.title,
          season: selection.seasonNumber,
          episode: selection.episodeNumber,
          seasonEpisodes: episodes,
        );
      } else {
        if (mounted) {
          TopNotification.show(
            context,
            message: 'لا توجد حلقات متاحة',
            type: NotificationType.warning,
          );
        }
      }
    } catch (e) {
      debugPrint('Error fetching first episode: $e');
      if (mounted) {
        TopNotification.show(
          context,
          message: 'حدث خطأ في تحميل الحلقة',
          type: NotificationType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: AppLoader()),
      );
    }

    final resumeEntry = _resumeEntry;
    final isShooflive =
        _details?.source == ContentSource.shooflive ||
        widget.movie.source == ContentSource.shooflive;
    return Scaffold(
      // AppColors.background, not pure black: the hero gradient fades into
      // this exact colour. A pure-black page left a visible seam under it.
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          _details == null
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        CupertinoIcons.exclamationmark_triangle,
                        color: CupertinoColors.systemRed,
                        size: 48,
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'فشل تحميل التفاصيل',
                        style: TextStyle(
                          color: CupertinoColors.systemGrey,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 24),
                      ElevatedButton.icon(
                        onPressed: _loadDetails,
                        icon: const Icon(
                          CupertinoIcons.refresh,
                          color: Colors.black,
                          size: 16,
                        ),
                        label: const Text(
                          'إعادة المحاولة',
                          style: TextStyle(
                            color: Colors.black,
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(
                            0xFFFFC107,
                          ), // Gold/Yellow primary
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.bottomLeft,
                        children: [
                          // Fixed Height Poster Area
                          SizedBox(
                            height: () {
                              final isLandscape =
                                  MediaQuery.of(context).orientation ==
                                  Orientation.landscape;
                              if (isLandscape) {
                                return MediaQuery.of(context).size.height *
                                    0.72;
                              }
                              final w = MediaQuery.of(context).size.width;
                              if (w >= 1024) {
                                return MediaQuery.of(context).size.height *
                                    0.38;
                              }
                              if (w >= 600) {
                                return MediaQuery.of(context).size.height *
                                    0.45;
                              }
                              // 0.48 (was 0.56) lifts the whole block, so the
                              // title, story and tabs start higher up the page.
                              return MediaQuery.of(context).size.height * 0.48;
                            }(),
                            width: double.infinity,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (!_isTrailerLoaded)
                                  Hero(
                                    tag: widget.movie.contentUrl,
                                    child: AppCachedImage(
                                      imageUrl:
                                          (_details?.backdropUrl != null &&
                                              _details!.backdropUrl!.isNotEmpty)
                                          ? _details!.backdropUrl!
                                          : (_details?.imageUrl.isNotEmpty ??
                                                false)
                                          ? _details!.imageUrl
                                          : widget.movie.imageUrl,
                                      // cover, not fill: fill stretched the
                                      // artwork to the hero box, so a title
                                      // without a wide backdrop (most films)
                                      // showed a squashed poster while a
                                      // series with a backdrop looked right.
                                      fit: BoxFit.cover,
                                      width: double.infinity,
                                      height: double.infinity,
                                    ),
                                  ),
                                if (_isTrailerLoaded &&
                                    _videoController != null &&
                                    _videoController!.value.isInitialized)
                                  FittedBox(
                                    fit: BoxFit.cover,
                                    clipBehavior: Clip.hardEdge,
                                    child: SizedBox(
                                      width: _videoController!.value.size.width,
                                      height:
                                          _videoController!.value.size.height,
                                      child: VideoPlayer(_videoController!),
                                    ),
                                  ),
                                const IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Color(0x55000000),
                                          Color(0x00000000),
                                          Color(0xB0000000),
                                          AppColors.background,
                                        ],
                                        stops: [0, 0.25, 0.77, 1],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Keep FaselPlus's original title and metadata layout.
                          if (!isShooflive)
                            Positioned(
                              bottom:
                                  -2, // Extends 2px below stack to obliterate rounding seams
                              left: 0,
                              right: 0,
                              child: Container(
                                width: double.infinity,
                                padding: EdgeInsets.fromLTRB(
                                  20,
                                  MediaQuery.of(context).orientation ==
                                          Orientation.landscape
                                      ? 32
                                      : 56,
                                  MediaQuery.of(context).orientation ==
                                          Orientation.landscape
                                      ? AppSizes.detailsPosterWidth(context) +
                                            36.0
                                      : AppSizes.detailsPosterWidth(context) +
                                            44.0,
                                  // Bottom padding positions the title block: it is
                                  // anchored to the fold, so a smaller value drops
                                  // the title and its metadata lower. 44 → 36 → 28.
                                  28,
                                ),
                                child: SafeArea(
                                  top: false,
                                  bottom: false,
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: Directionality(
                                      textDirection: TextDirection.ltr,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _AnimatedDetailsTitle(
                                            text: _details!.title,
                                          ),
                                          // Tighter: the title block was eating
                                          // vertical space the overview needs.
                                          const SizedBox(height: 6),
                                          SingleChildScrollView(
                                            scrollDirection: Axis.horizontal,
                                            child: Row(
                                              children: [
                                                // Rating
                                                Text(
                                                  _details!.imdbRating ??
                                                      _details!.rating,
                                                  style: TextStyle(
                                                    color: CupertinoColors
                                                        .systemGrey,
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: context.isPhone
                                                        ? 12.5
                                                        : 15,
                                                  ),
                                                ),
                                                const SizedBox(
                                                  width: AppSizes.paddingSmall,
                                                ),

                                                // IMDb Logo
                                                ClipRRect(
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                  child: Image.asset(
                                                    'assets/images/imdb.png',
                                                    height: 12,
                                                    fit: BoxFit.contain,
                                                    errorBuilder:
                                                        (
                                                          context,
                                                          error,
                                                          stackTrace,
                                                        ) {
                                                          return Container(
                                                            padding:
                                                                const EdgeInsets.symmetric(
                                                                  horizontal: 4,
                                                                ),
                                                            decoration: BoxDecoration(
                                                              color:
                                                                  const Color(
                                                                    0xFFF5C518,
                                                                  ),
                                                              borderRadius:
                                                                  BorderRadius.circular(
                                                                    4,
                                                                  ),
                                                            ),
                                                            child: const Text(
                                                              'IMDb',
                                                              style: TextStyle(
                                                                color: Colors
                                                                    .black,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w900,
                                                                fontSize: 11.5,
                                                              ),
                                                            ),
                                                          );
                                                        },
                                                  ),
                                                ),
                                                const SizedBox(width: 12),
                                                // Year
                                                if (_details!.year !=
                                                    'N/A') ...[
                                                  Text(
                                                    _details!.year,
                                                    style: TextStyle(
                                                      color: CupertinoColors
                                                          .systemGrey,
                                                      fontSize: context.isPhone
                                                          ? 12.5
                                                          : 15,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 12),
                                                ],
                                                // Age Rating
                                                if (_details!.ageRating !=
                                                        null &&
                                                    _details!
                                                        .ageRating!
                                                        .isNotEmpty) ...[
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 4,
                                                          vertical: 1,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      border: Border.all(
                                                        color: Colors.white54,
                                                        width: 1,
                                                      ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            4,
                                                          ),
                                                    ),
                                                    child: Text(
                                                      _details!.ageRating!,
                                                      style: TextStyle(
                                                        color: Colors.white,
                                                        fontSize:
                                                            context.isPhone
                                                            ? 12.5
                                                            : 15,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          if (_details!.countries.isNotEmpty)
                                            Text(
                                              _details!.countries.join(' , '),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              textAlign: TextAlign.right,
                                              style: TextStyle(
                                                color:
                                                    CupertinoColors.systemGrey,
                                                fontSize: context.isPhone
                                                    ? 12.5
                                                    : 15,
                                                height: 1.3,
                                              ),
                                            ),
                                          if (_details!.countries.isNotEmpty)
                                            const SizedBox(height: 4),
                                          // Genres & Countries Combined
                                          Builder(
                                            builder: (context) {
                                              final List<String> parts = [];
                                              if (_details!.genres.isNotEmpty) {
                                                parts.add(
                                                  _details!.genres.join(' , '),
                                                );
                                              }
                                              if (parts.isEmpty) {
                                                return const SizedBox.shrink();
                                              }

                                              return Text(
                                                parts.join('  •  '),
                                                textAlign: TextAlign.right,
                                                style: TextStyle(
                                                  color: CupertinoColors
                                                      .systemGrey,
                                                  fontSize: context.isPhone
                                                      ? 12.5
                                                      : 15,
                                                  height: 1.4,
                                                ),
                                              );
                                            },
                                          ),
                                          if (_details!
                                              .languages
                                              .isNotEmpty) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              _details!.languages.join(' , '),
                                              textAlign: TextAlign.right,
                                              style: TextStyle(
                                                color:
                                                    CupertinoColors.systemGrey,
                                                fontSize: context.isPhone
                                                    ? 12.5
                                                    : 15,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ), // Close Directionality
                                  ), // Close Align
                                ), // Close SafeArea
                              ), // Close Container
                            ), // Close Positioned
                          Positioned(
                            left: isShooflive ? 20 : null,
                            right: isShooflive ? 20 : 14,
                            bottom: 6,
                            child: isShooflive
                                ? Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        _details!.title,
                                        textAlign: TextAlign.center,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: AppColors.onSurface,
                                          fontSize: 21,
                                          fontWeight: FontWeight.bold,
                                          height: 1.15,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      _buildHeaderPoster(context),
                                    ],
                                  )
                                : _buildHeaderPoster(context),
                          ),
                          if (_isTrailerLoaded)
                            Positioned(
                              bottom: 100,
                              left: 20,
                              child: GestureDetector(
                                onTap: _toggleMute,
                                child: Container(
                                  padding: const EdgeInsets.all(
                                    AppSizes.paddingSmall,
                                  ),
                                  decoration: const BoxDecoration(
                                    color: Colors.black45,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    _isMuted
                                        ? Icons.volume_off
                                        : Icons.volume_up,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                ),
                              ),
                            ),
                        ], // Close Stack children
                      ), // Close Stack

                      SafeArea(
                        top: false,
                        bottom: false,
                        child: Padding(
                          // On a wide screen the story ran the full 1032 px —
                          // roughly 110 characters a line, which is harder to
                          // read the wider it gets. Pad the sides to hold a
                          // comfortable measure instead of inflating the font.
                          padding: EdgeInsets.fromLTRB(
                            _readingSidePad(context),
                            0,
                            _readingSidePad(context),
                            AppSizes.paddingLarge,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _details!.description,
                                // 13.5 px is a phone size; on an iPad the story
                                // block is the main reading surface and needs more.
                                style: TextStyle(
                                  fontSize: context.isPhone ? 13.5 : 16.5,
                                  height: 1.45,
                                  color: AppColors.onSurfaceSecondary,
                                ),
                              ),
                              const SizedBox(height: 24),
                              Center(
                                child: PremiumWatchButton(
                                  contentUrl: widget.movie.contentUrl,
                                  service: widget.service,
                                  profile: widget.profile,
                                  // Saved with the entry so "قائمتي" can show
                                  // the artwork and reopen the title.
                                  posterUrl: _details!.imageUrl.isNotEmpty
                                      ? _details!.imageUrl
                                      : widget.movie.imageUrl,
                                  onPlayTap: () {
                                    final uri = Uri.tryParse(
                                      widget.movie.contentUrl,
                                    );
                                    final explicitEpisode =
                                        uri != null &&
                                        (uri.queryParameters.containsKey(
                                              'episode_id',
                                            ) ||
                                            uri.queryParameters.containsKey(
                                              'playback',
                                            ));
                                    if (explicitEpisode) {
                                      _openWatchLink(widget.movie.contentUrl);
                                      return;
                                    }

                                    if (_details!.isSeries) {
                                      // Resume the exact episode and second the
                                      // viewer stopped at.
                                      final resume = resumeEntry;
                                      final resumeUrl = resume?.watchUrl;
                                      if (resume != null &&
                                          resumeUrl != null &&
                                          resumeUrl.isNotEmpty) {
                                        _openWatchLink(
                                          resumeUrl,
                                          subtitle:
                                              'الحلقة ${resume.episode ?? ''}',
                                          season: resume.season,
                                          episode: resume.episode,
                                        );
                                        return;
                                      }
                                      _playFirstEpisode();
                                    } else if (_details!.watchUrl != null) {
                                      _openWatchLink(_details!.watchUrl!);
                                    }
                                  },
                                  title: _details!.isSeries
                                      ? (resumeEntry != null
                                            ? 'أكمل الحلقة'
                                            : (Uri.tryParse(
                                                        widget.movie.contentUrl,
                                                      )?.queryParameters
                                                      .containsKey(
                                                        'episode_id',
                                                      ) ??
                                                  false)
                                            ? 'شاهد الحلقة'
                                            : 'شاهد الآن')
                                      : 'تشغيل الفيلم',
                                  subtitle: _details!.isSeries
                                      ? (resumeEntry != null
                                            ? 'الموسم ${resumeEntry.season ?? 1} : الحلقة ${resumeEntry.episode}'
                                            : (Uri.tryParse(
                                                        widget.movie.contentUrl,
                                                      )?.queryParameters
                                                      .containsKey(
                                                        'episode_id',
                                                      ) ??
                                                  false)
                                            ? widget.movie.title
                                            : 'الموسم 1 : الحلقة 1')
                                      : null,
                                  contentType: _details!.isSeries
                                      ? 'tv'
                                      : 'movies',
                                  section: _details!.isSeries
                                      ? 'series'
                                      : 'movies',
                                ),
                              ),

                              const SizedBox(height: 32),

                              // --- SERIES/MOVIE LOGIC (Tabs) ---
                              if (_details!.isSeries) ...[
                                Row(
                                  children: [
                                    _buildTabItem('الحلقات', 0),
                                    const SizedBox(width: 24),
                                    _buildTabItem('طاقم العمل', 1),
                                    const SizedBox(width: 24),
                                    _buildTabItem('أعمال مشابهة', 2),
                                  ],
                                ),
                                const SizedBox(height: 8),

                                Column(
                                  children: [
                                    Visibility(
                                      visible: _selectedTabIndex == 0,
                                      maintainState: true,
                                      child: EpisodesSection(
                                        details: _details!,
                                        service: widget.service,
                                        movie: widget.movie,
                                        initialSeasonId: _initialSeasonId,
                                        highlightEpisodeUrl:
                                            _highlightEpisodeUrl,
                                        resumeEntry: resumeEntry,
                                        finishedEntries: _finishedEntries,
                                      ),
                                    ),
                                    if (_selectedTabIndex == 1)
                                      CastSection(
                                        cast: _details!.cast,
                                        service: widget.service,
                                      ),
                                    if (_selectedTabIndex == 2)
                                      RelatedGrid(
                                        related: _details!.related,
                                        service: widget.service,
                                        profile: widget.profile,
                                      ),
                                  ],
                                ),
                              ] else ...[
                                Row(
                                  children: [
                                    _buildTabItem('طاقم العمل', 0),
                                    const SizedBox(width: 24),
                                    _buildTabItem('أعمال مشابهة', 1),
                                  ],
                                ),
                                const SizedBox(height: 8),

                                if (_selectedTabIndex == 0) ...[
                                  CastSection(
                                    cast: _details!.cast,
                                    service: widget.service,
                                  ),
                                ] else ...[
                                  RelatedGrid(
                                    related: _details!.related,
                                    service: widget.service,
                                    profile: widget.profile,
                                  ),
                                ],
                              ],
                              const SizedBox(height: 12),
                            ],
                          ),
                        ),
                      ), // Close SafeArea
                    ],
                  ),
                ),
          // Floating Back Button
          Positioned(
            top: MediaQuery.of(context).orientation == Orientation.landscape
                ? 24.0
                : MediaQuery.of(context).padding.top + 10.0,
            right: 16.0 + MediaQuery.of(context).padding.right,
            child: const AppBackButton(),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderPoster(BuildContext context) {
    final isShooflive =
        _details?.source == ContentSource.shooflive ||
        widget.movie.source == ContentSource.shooflive;
    // Shooflive's centred landscape art sits under its title, not beside it.
    final posterWidth = isShooflive
        ? (MediaQuery.sizeOf(context).width * 0.46)
              .clamp(160.0, 220.0)
              .clamp(0.0, MediaQuery.sizeOf(context).width - 40.0)
        : AppSizes.detailsPosterWidth(context);
    final posterHeight = isShooflive
        ? posterWidth / PosterCard.landscapeAspectRatio
        : posterWidth * 1.48;
    final posterUrl = (_details?.imageUrl.isNotEmpty ?? false)
        ? _details!.imageUrl
        : widget.movie.imageUrl;

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: posterWidth,
        height: posterHeight,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white24, width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: isShooflive
            ? LandscapePosterArt(imageUrl: posterUrl)
            : ColoredBox(
                color: AppColors.surface,
                child: AppCachedImage(imageUrl: posterUrl, fit: BoxFit.fill),
              ),
      ),
    );
  }

  /// Side padding that keeps the story column readable on a wide screen.
  ///
  /// Below 600 px the phone padding is correct. Above it the content is centred
  /// at 820 px, which lands a 16.5 px story at roughly 65 characters a line —
  /// inside the comfortable reading range, without changing the font size.
  double _readingSidePad(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width < 600) return AppSizes.paddingLarge;
    return ((width - 820) / 2).clamp(AppSizes.paddingLarge, double.infinity);
  }

  Widget _buildTabItem(String title, int index) {
    final bool isSelected = _selectedTabIndex == index;
    return GestureDetector(
      onTap: () => setState(() => _selectedTabIndex = index),
      child: Container(
        padding: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: isSelected ? Colors.white : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          title,
          style: TextStyle(
            fontSize: context.isPhone ? 13.5 : 16,
            fontWeight: FontWeight.w600,
            color: isSelected ? Colors.white : Colors.white38,
          ),
        ),
      ),
    );
  }
}

/// Large title that breathes: it starts at its resting size and scales up and
/// down slowly so the details header feels alive without being loud.
/// The details title. Fixed size on purpose: it used to pulse between two
/// scales, which moved the whole header and read as jitter.
class _AnimatedDetailsTitle extends StatelessWidget {
  const _AnimatedDetailsTitle({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final fontSize = width >= 1024 ? 31.0 : (width >= 600 ? 26.0 : 21.0);

    return Text(
      text,
      // The details header is an LTR block (poster on the left, text column on
      // the right); the title follows that direction instead of flipping each
      // mixed Arabic/Latin name.
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.left,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: fontSize,
        fontWeight: FontWeight.bold,
        height: 1.1,
        letterSpacing: -0.3,
        color: AppColors.onSurface,
      ),
    );
  }
}
