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
import 'package:fasel_plus/services/episode_reminder_service.dart';
import 'package:fasel_plus/services/series_schedule_service.dart';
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
  final SeriesScheduleService? scheduleService;
  final EpisodeReminderService? reminderService;
  final Future<ContentDetails?>? prefetchedDetails;

  const ContentDetailsPage({
    super.key,
    required this.service,
    required this.movie,
    this.profile,
    this.enableAutoScroll = false,
    this.scheduleService,
    this.reminderService,
    this.prefetchedDetails,
  });

  /// Starts the metadata request before the route transition begins. Every
  /// details entry point should use this factory so the page joins the same
  /// in-flight/cache entry instead of starting a second request in initState.
  static Route<void> prefetchRoute({
    required FaselService service,
    required Movie movie,
    UserProfile? profile,
    bool enableAutoScroll = false,
    SeriesScheduleService? scheduleService,
    EpisodeReminderService? reminderService,
    bool useMaterialTransition = false,
  }) {
    final prefetchedDetails = service.fetchDetails(
      movie.contentUrl,
      sourceCategory: movie.sourceCategory,
    );
    // Attach an error handler before the route builder gets its first frame;
    // the page still awaits the original future and renders its error state.
    unawaited(prefetchedDetails.then<void>((_) {}, onError: (Object _) {}));
    final page = ContentDetailsPage(
      service: service,
      movie: movie,
      profile: profile,
      enableAutoScroll: enableAutoScroll,
      scheduleService: scheduleService,
      reminderService: reminderService,
      prefetchedDetails: prefetchedDetails,
    );
    return useMaterialTransition
        ? MaterialPageRoute<void>(builder: (_) => page)
        : CupertinoPageRoute<void>(builder: (_) => page);
  }

  @override
  State<ContentDetailsPage> createState() => _ContentDetailsPageState();
}

class _ContentDetailsPageState extends State<ContentDetailsPage>
    with RouteAware {
  ContentDetails? _details;
  bool _isLoading = true;
  int _selectedTabIndex = 0;
  late final SeriesScheduleService _scheduleService;
  late final EpisodeReminderService _reminderService;
  SeriesScheduleEntry? _nextAiringEntry;
  EpisodeReminder? _airingReminder;
  bool _airingReminderEnabled = false;
  bool _airingReminderBusy = false;

  // Trailer Video State
  VideoPlayerController? _videoController;
  bool _isTrailerLoaded = false;
  bool _isMuted = true;

  // Stale async guards
  int _detailsLoadId = 0;
  bool _usedPrefetchedDetails = false;

  // Auto-navigation for continue watching
  String? _initialSeasonId;
  String? _highlightEpisodeUrl;

  /// Newest local resume point for this title, used to turn the watch button
  /// into «أكمل الحلقة» and resume the exact episode and second.
  ResumeEntry? _resumeEntry;

  /// Completed episodes/films for this title, used for the checkmark on the
  /// episode row and the «تمت المشاهدة» state.
  List<ResumeEntry> _finishedEntries = const [];

  @override
  void initState() {
    super.initState();
    _scheduleService =
        widget.scheduleService ??
        SeriesScheduleService(shoofliveService: widget.service.shooflive);
    _reminderService =
        widget.reminderService ?? EpisodeReminderService.instance;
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

  String get _displayTitle {
    final title = _details?.title ?? widget.movie.title;
    final isShooflive =
        _details?.source == ContentSource.shooflive ||
        widget.movie.source == ContentSource.shooflive;
    return isShooflive ? SeriesScheduleService.cleanSeriesTitle(title) : title;
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    _videoController?.dispose();
    super.dispose();
  }

  void _loadDetails() async {
    final currentLoadId = ++_detailsLoadId;
    // A failed prefetched request must not be replayed on "Retry": obtain a
    // fresh network request instead of awaiting the same failed Future forever.
    final prefetched = _usedPrefetchedDetails ? null : widget.prefetchedDetails;
    _usedPrefetchedDetails = true;
    setState(() {
      _isLoading = true;
    });
    try {
      final details =
          await (prefetched ??
              widget.service.fetchDetails(
                widget.movie.contentUrl,
                sourceCategory: widget.movie.sourceCategory,
              ));
      if (currentLoadId != _detailsLoadId || !mounted) return;
      setState(() {
        _details = details;
        _isLoading = false;
      });
      if (details != null) {
        unawaited(_loadShoofliveAiring(details, currentLoadId));
      }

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

  /// Adds weekly airing actions only for ShoofLive series with a matching
  /// entry in the current schedule.
  Future<void> _loadShoofliveAiring(ContentDetails details, int loadId) async {
    final isShooflive =
        details.source == ContentSource.shooflive ||
        widget.movie.source == ContentSource.shooflive;
    if (!isShooflive || !details.isSeries) return;

    try {
      final entries = await _scheduleService.fetchWeeklySchedule();
      final reminders = await _reminderService.loadAndSync();
      if (!mounted || loadId != _detailsLoadId) return;

      final candidateTitles = <String>{
        SeriesScheduleService.normalizedSeriesTitle(details.title),
        SeriesScheduleService.normalizedSeriesTitle(widget.movie.title),
      }..remove('');
      final matches = SeriesScheduleService.deduplicateEntries(
        entries.where((entry) {
          final title = SeriesScheduleService.normalizedSeriesTitle(
            entry.title,
          );
          return candidateTitles.contains(title);
        }),
      );
      if (matches.isEmpty) {
        setState(() {
          _nextAiringEntry = null;
          _airingReminder = null;
          _airingReminderEnabled = false;
        });
        return;
      }

      final today = DateTime.now().weekday;
      matches.sort((first, second) {
        final firstDelta =
            (first.weekday - today + DateTime.daysPerWeek) %
            DateTime.daysPerWeek;
        final secondDelta =
            (second.weekday - today + DateTime.daysPerWeek) %
            DateTime.daysPerWeek;
        return firstDelta.compareTo(secondDelta);
      });
      final nextAiring = matches.first;
      EpisodeReminder? matchingReminder;
      for (final reminder in reminders) {
        if (reminder.enabled &&
            reminder.weekday == nextAiring.weekday &&
            (reminder.id == nextAiring.id ||
                candidateTitles.contains(
                  SeriesScheduleService.normalizedSeriesTitle(reminder.title),
                ))) {
          matchingReminder = reminder;
          break;
        }
      }
      setState(() {
        _nextAiringEntry = nextAiring;
        _airingReminder = matchingReminder;
        _airingReminderEnabled = matchingReminder != null;
      });
    } catch (_) {
      // Schedule data is optional; the series page remains usable without it.
    }
  }

  Future<void> _toggleAiringReminder() async {
    final entry = _nextAiringEntry;
    if (entry == null || _airingReminderBusy) return;
    final enabling = !_airingReminderEnabled;
    if (enabling && !_reminderService.supportsLocalNotifications) {
      TopNotification.show(
        context,
        message: 'التذكير متاح على أجهزة Android و iOS و macOS فقط.',
        type: NotificationType.info,
      );
      return;
    }

    setState(() => _airingReminderBusy = true);
    try {
      if (enabling) {
        final allowed = await _reminderService.requestNotificationPermission();
        if (!mounted) return;
        if (!allowed) {
          TopNotification.show(
            context,
            message: 'اسمح بالإشعارات لتصلك الحلقة يوم العرض.',
            type: NotificationType.warning,
          );
          return;
        }
      }
      final reminderEntry = enabling
          ? entry
          : (_airingReminder?.scheduleEntry ?? entry);
      await _reminderService.setReminder(reminderEntry, enabled: enabling);
      if (!mounted) return;
      setState(() {
        _airingReminderEnabled = enabling;
        _airingReminder = enabling
            ? EpisodeReminder.fromSchedule(entry, enabled: true)
            : null;
      });
      TopNotification.show(
        context,
        message: enabling
            ? 'سيصلك تذكير يوم ${_airingWeekdayLabel(entry.weekday)}.'
            : 'تم إيقاف تذكير $_displayTitle.',
        type: enabling ? NotificationType.success : NotificationType.info,
      );
    } catch (_) {
      if (mounted) {
        TopNotification.show(
          context,
          message: 'تعذر حفظ التذكير. حاول مرة أخرى.',
          type: NotificationType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _airingReminderBusy = false);
    }
  }

  static const List<String> _airingWeekdays = [
    '',
    'الإثنين',
    'الثلاثاء',
    'الأربعاء',
    'الخميس',
    'الجمعة',
    'السبت',
    'الأحد',
  ];

  String _airingWeekdayLabel(int weekday) {
    final delta =
        (weekday - DateTime.now().weekday + DateTime.daysPerWeek) %
        DateTime.daysPerWeek;
    return delta == 0 ? 'اليوم' : _airingWeekdays[weekday];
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
    final decodedUrl = MirrorStreamService.decodeUrlSafely(
      url,
    ).replaceAll(RegExp(r'[-–_]'), ' ');
    final markers = MirrorStreamService.parseEpisodeMarkers(
      '${subtitle ?? ''} $decodedUrl',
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
            title: _displayTitle,
            episodeTitle: subtitle ?? 'الحلقة',
            posterUrl: _details?.imageUrl ?? widget.movie.imageUrl,
            season: season ?? markers.season,
            episode: episode ?? markers.episode,
            seasonEpisodes: seasonEpisodes,
            shoofliveService: widget.service.shooflive,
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
                          backgroundColor: AppColors.primary,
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

                          // Keep the title above the artwork and metadata below it
                          // for both content sources, with a centered, readable stack.
                          Positioned(
                            left: _readingSidePad(context),
                            right: _readingSidePad(context),
                            bottom: 6,
                            child: SafeArea(
                              top: false,
                              bottom: false,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _displayTitle,
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: AppColors.onSurface,
                                      fontSize: context.isPhone ? 21 : 26,
                                      fontWeight: FontWeight.bold,
                                      height: 1.15,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  _buildHeaderPoster(context),
                                  const SizedBox(height: 10),
                                  isShooflive
                                      ? _buildShoofliveMetadata(context)
                                      : _buildDetailsHeaderContent(
                                          context,
                                          includeTitle: false,
                                        ),
                                ],
                              ),
                            ),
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
                              _buildPrimaryActions(
                                watchButton: PremiumWatchButton(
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
                                            ? _displayTitle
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
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      _buildTabItem('الحلقات', 0),
                                      const SizedBox(width: 24),
                                      _buildTabItem('طاقم العمل', 1),
                                      const SizedBox(width: 24),
                                      _buildTabItem('أعمال مشابهة', 2),
                                    ],
                                  ),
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
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      _buildTabItem('طاقم العمل', 0),
                                      const SizedBox(width: 24),
                                      _buildTabItem('أعمال مشابهة', 1),
                                    ],
                                  ),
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

  Widget _buildShoofliveMetadata(BuildContext context) {
    final details = _details!;
    final facts = <String>[
      if (details.year.trim().isNotEmpty && details.year != 'N/A') details.year,
      ...details.countries,
      ...details.genres,
      ...details.languages,
      if (details.status != null) details.status!,
      if (details.seasonCount != null) details.seasonCount!,
      if (details.episodeCount != null) details.episodeCount!,
    ].map((value) => value.trim()).where((value) => value.isNotEmpty).toList();
    if (facts.isEmpty) return const SizedBox.shrink();

    return Center(
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Text(
          facts.join('  ·  '),
          textAlign: TextAlign.center,
          softWrap: true,
          style: TextStyle(
            color: CupertinoColors.systemGrey,
            fontSize: context.isPhone ? 12.5 : 15,
            height: 1.5,
          ),
        ),
      ),
    );
  }

  Widget _buildDetailsHeaderContent(
    BuildContext context, {
    bool includeTitle = true,
  }) {
    final details = _details!;
    final rating = details.imdbRating?.trim().isNotEmpty == true
        ? details.imdbRating!.trim()
        : details.rating.trim();
    final statusFacts = [
      details.status,
      details.seasonCount,
      details.episodeCount,
    ].whereType<String>().where((value) => value.trim().isNotEmpty).toList();

    return Align(
      alignment: Alignment.centerRight,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (includeTitle) ...[
              _AnimatedDetailsTitle(text: _displayTitle),
              const SizedBox(height: 6),
            ],
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (rating.isNotEmpty) ...[
                    Text(
                      rating,
                      style: TextStyle(
                        color: CupertinoColors.systemGrey,
                        fontWeight: FontWeight.bold,
                        fontSize: context.isPhone ? 12.5 : 15,
                      ),
                    ),
                    const SizedBox(width: AppSizes.paddingSmall),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Image.asset(
                        'assets/images/imdb.png',
                        height: 12,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) {
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF5C518),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'IMDb',
                              style: TextStyle(
                                color: Colors.black,
                                fontWeight: FontWeight.w900,
                                fontSize: 11.5,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  if (details.year != 'N/A') ...[
                    Text(
                      details.year,
                      style: TextStyle(
                        color: CupertinoColors.systemGrey,
                        fontSize: context.isPhone ? 12.5 : 15,
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  if (details.ageRating?.isNotEmpty ?? false)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.white54, width: 1),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        details.ageRating!,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: context.isPhone ? 12.5 : 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            if (details.countries.isNotEmpty)
              Text(
                details.countries.join(' , '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: CupertinoColors.systemGrey,
                  fontSize: context.isPhone ? 12.5 : 15,
                  height: 1.3,
                ),
              ),
            if (details.countries.isNotEmpty) const SizedBox(height: 4),
            if (details.genres.isNotEmpty)
              Text(
                details.genres.join(' , '),
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: CupertinoColors.systemGrey,
                  fontSize: context.isPhone ? 12.5 : 15,
                  height: 1.4,
                ),
              ),
            if (details.languages.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                details.languages.join(' , '),
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: CupertinoColors.systemGrey,
                  fontSize: context.isPhone ? 12.5 : 15,
                ),
              ),
            ],
            if (statusFacts.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                statusFacts.join(' • '),
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: CupertinoColors.systemGrey,
                  fontSize: context.isPhone ? 12.5 : 15,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPrimaryActions({required Widget watchButton}) {
    final details = _details;
    final shoofliveSeries =
        details?.isSeries == true &&
        (details?.source == ContentSource.shooflive ||
            widget.movie.source == ContentSource.shooflive) &&
        _nextAiringEntry != null;
    if (!shoofliveSeries) return Center(child: watchButton);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Row(
        mainAxisSize: MainAxisSize.max,
        children: [
          Flexible(
            child: Align(
              alignment: Alignment.center,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.center,
                child: watchButton,
              ),
            ),
          ),
          const SizedBox(width: 8),
          _buildNextAiringBadge(),
          const SizedBox(width: 8),
          _buildAiringReminderButton(),
        ],
      ),
    );
  }

  Widget _buildAiringReminderButton() {
    final entry = _nextAiringEntry!;
    final weekday = _airingWeekdayLabel(entry.weekday);
    return Semantics(
      button: true,
      toggled: _airingReminderEnabled,
      label: _airingReminderEnabled
          ? 'إيقاف تذكير $_displayTitle'
          : 'تفعيل تذكير يوم $weekday',
      child: Tooltip(
        message: _airingReminderEnabled
            ? 'إيقاف تذكير يوم $weekday'
            : 'تذكير يوم $weekday',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: _airingReminderBusy ? null : _toggleAiringReminder,
            borderRadius: BorderRadius.circular(12),
            // Keep a 44px tap target while making the visible control quieter.
            child: SizedBox.square(
              dimension: 44,
              child: Center(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: _airingReminderEnabled
                        ? const Color(0xFF173628)
                        : AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: _airingReminderEnabled
                          ? const Color(0xFF2B7952)
                          : AppColors.border,
                    ),
                  ),
                  child: _airingReminderBusy
                      ? const Padding(
                          padding: EdgeInsets.all(9),
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Color(0xFF8CE0AE),
                          ),
                        )
                      : Icon(
                          _airingReminderEnabled
                              ? CupertinoIcons.bell_fill
                              : CupertinoIcons.bell,
                          size: 16,
                          color: _airingReminderEnabled
                              ? const Color(0xFF8CE0AE)
                              : AppColors.textPrimary,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNextAiringBadge() {
    final entry = _nextAiringEntry!;
    final dayLabel = _airingWeekdayLabel(entry.weekday);
    return Semantics(
      label: 'موعد العرض التالي: $dayLabel',
      child: Container(
        width: 84,
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        decoration: BoxDecoration(
          color: const Color(0xFF122B20),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFF285C40)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              'موعد العرض التالي',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Color(0xFF9BCBAA),
                fontSize: 8,
                height: 1.05,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              dayLabel,
              maxLines: 1,
              style: const TextStyle(
                color: Color(0xFFB9F2CB),
                fontSize: 10,
                height: 1.05,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  double _detailsPosterWidth(BuildContext context) {
    final isShooflive =
        _details?.source == ContentSource.shooflive ||
        widget.movie.source == ContentSource.shooflive;
    return isShooflive
        ? (MediaQuery.sizeOf(context).width * 0.46)
              .clamp(160.0, 220.0)
              .clamp(0.0, MediaQuery.sizeOf(context).width - 40.0)
        : AppSizes.detailsPosterWidth(context);
  }

  Widget _buildHeaderPoster(BuildContext context) {
    final isShooflive =
        _details?.source == ContentSource.shooflive ||
        widget.movie.source == ContentSource.shooflive;
    final posterWidth = _detailsPosterWidth(context);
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
