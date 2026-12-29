import 'dart:async';
import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/models/watch_data.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/features/profile/downloads_page.dart';
import 'package:fasel_plus/features/player/video_player_page.dart';
import 'package:fasel_plus/features/player/shooflive_player_page.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';

class EpisodesSection extends StatefulWidget {
  final ContentDetails details;
  final FaselService service;
  final Movie movie;
  final String? initialSeasonId;
  final String? highlightEpisodeUrl;

  /// Newest resume point for this title; marks the episode with an «أكمل» badge.
  final ResumeEntry? resumeEntry;

  /// Completed episodes for this title. Draws a neutral check under the episode
  /// number so «تمت المشاهدة» is visible inside the list too.
  final List<ResumeEntry> finishedEntries;

  const EpisodesSection({
    super.key,
    required this.details,
    required this.service,
    required this.movie,
    this.initialSeasonId,
    this.highlightEpisodeUrl,
    this.resumeEntry,
    this.finishedEntries = const [],
  });

  @override
  State<EpisodesSection> createState() => _EpisodesSectionState();
}

class _EpisodesSectionState extends State<EpisodesSection> {
  String? _selectedSeasonId;
  List<Episode> _currentEpisodes = [];
  bool _isLoadingEpisodes = false;
  int _seasonLoadId = 0;
  int _viewCountsLoadId = 0;
  Map<int, int> _seasonViewCounts = const {};
  final Set<String> _loadingDownloads = {};
  final ScrollController _scrollController = ScrollController();
  String? _highlightEpisodeUrl;

  @override
  void initState() {
    super.initState();
    _highlightEpisodeUrl = widget.highlightEpisodeUrl;
    _currentEpisodes = widget.details.episodes;

    if (widget.details.seasons.isNotEmpty) {
      // Check if we have an initial season to auto-select
      if (widget.initialSeasonId != null &&
          widget.details.seasons.any((s) => s.id == widget.initialSeasonId)) {
        _selectedSeasonId = widget.initialSeasonId;
        // Load episodes for this season if it differs from the default
        if (_selectedSeasonId != widget.details.seasons.first.id) {
          _loadInitialSeason();
        } else {
          _scheduleScrollToHighlight();
        }
      } else {
        _selectedSeasonId = widget.details.seasons.first.id;
        _scheduleScrollToHighlight();
      }
    } else {
      // For items without seasons (like movies in a list or simple show layouts)
      _scheduleScrollToHighlight();
    }

    if (widget.details.seasons.isNotEmpty &&
        widget.details.source != ContentSource.shooflive) {
      unawaited(_loadSeasonViewCounts());
    }
  }

  Future<void> _loadSeasonViewCounts() async {
    final requestId = ++_viewCountsLoadId;
    try {
      final counts = await widget.service.fetchMirrorSeasonViewCounts(
        widget.details.title,
      );
      if (!mounted || requestId != _viewCountsLoadId || counts.isEmpty) return;
      setState(() => _seasonViewCounts = counts);
    } catch (_) {
      // Mirror-only metadata must never block the FaselPlus episode selector.
    }
  }

  int? _viewCountFor(Season season, int index) {
    final number = MirrorStreamService.seasonNumberForLabel(season.name, index);
    return number < 1 ? null : _seasonViewCounts[number];
  }

  int? get _selectedSeasonViewCount {
    final seasons = widget.details.seasons;
    for (var index = 0; index < seasons.length; index++) {
      if (seasons[index].id == _selectedSeasonId) {
        return _viewCountFor(seasons[index], index);
      }
    }
    return null;
  }

  static String _formatViewCount(int count) => count
      .toString()
      .replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '٬');

  @override
  void didUpdateWidget(covariant EpisodesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.details.title != widget.details.title &&
        widget.details.seasons.isNotEmpty &&
        widget.details.source != ContentSource.shooflive) {
      _seasonViewCounts = const {};
      unawaited(_loadSeasonViewCounts());
    }
    final incoming = widget.initialSeasonId;
    if (incoming != null &&
        incoming != _selectedSeasonId &&
        widget.details.seasons.any((season) => season.id == incoming)) {
      setState(() => _selectedSeasonId = incoming);
      if (incoming != widget.details.seasons.first.id) {
        _loadInitialSeason();
      } else {
        _scheduleScrollToHighlight();
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// Loads episodes for the auto-selected initial season. Network errors must
  /// not escape this fire-and-forget callback during details-page construction.
  void _loadInitialSeason() {
    final seasonId = _selectedSeasonId;
    if (seasonId != null) unawaited(_loadSeasonEpisodes(seasonId));
  }

  Future<void> _loadSeasonEpisodes(String seasonId) async {
    final currentLoadId = ++_seasonLoadId;
    setState(() {
      _isLoadingEpisodes = true;
      _currentEpisodes = const [];
    });
    try {
      final titleId =
          FaselService.extractIdFromUrl(widget.movie.contentUrl) ?? '';
      final episodes = await widget.service.fetchSeasonEpisodes(
        titleId,
        seasonId,
      );
      if (!mounted || currentLoadId != _seasonLoadId) return;
      setState(() {
        _currentEpisodes = episodes;
        _isLoadingEpisodes = false;
      });
      _scheduleScrollToHighlight();
    } catch (error) {
      if (!mounted || currentLoadId != _seasonLoadId) return;
      debugPrint('Unable to load season episodes (${error.runtimeType}).');
      setState(() => _isLoadingEpisodes = false);
    }
  }

  /// Checks if an episode's watchUrl matches the highlight target
  bool _matchesHighlight(String watchUrl) {
    if (_highlightEpisodeUrl == null) return false;

    // 1. Precise ID match (best)
    final epId = FaselService.extractIdFromUrl(watchUrl);
    final hlId = FaselService.extractIdFromUrl(_highlightEpisodeUrl!);
    if (epId != null && hlId != null && epId == hlId) return true;

    // 2. Normalized URL match (fallback)
    // 2. Normalized Path match (fallback)
    String normalize(String u) {
      if (u.isEmpty) return u;
      String path = u;
      try {
        final uri = Uri.parse(u);
        if (uri.path.isNotEmpty) {
          path = uri.path;
        }
      } catch (_) {}
      return path.replaceAll(RegExp(r'/+$'), ''); // Remove trailing slashes
    }

    try {
      final normEp = normalize(watchUrl);
      final normHl = normalize(_highlightEpisodeUrl!);
      return normEp.isNotEmpty && normHl.isNotEmpty && normEp == normHl;
    } catch (_) {
      return watchUrl == _highlightEpisodeUrl;
    }
  }

  /// Scrolls the episodes list to the highlighted episode after build
  void _scheduleScrollToHighlight() {
    if (_highlightEpisodeUrl == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // 1. Wait if still loading (up to 2 seconds)
      int retryFetch = 0;
      while (_isLoadingEpisodes && retryFetch < 20) {
        await Future.delayed(const Duration(milliseconds: 100));
        retryFetch++;
      }

      // 2. Extra delay for the ListView to layout its children correctly
      await Future.delayed(const Duration(milliseconds: 200));

      if (!mounted ||
          !_scrollController.hasClients ||
          _currentEpisodes.isEmpty) {
        return;
      }

      final targetIndex = _currentEpisodes.indexWhere(
        (ep) => _matchesHighlight(ep.watchUrl),
      );

      if (targetIndex >= 0) {
        // ~86px per episode card
        final offset = targetIndex * 86.0;
        final maxScroll = _scrollController.position.maxScrollExtent;

        _scrollController.animateTo(
          offset.clamp(0.0, maxScroll),
          duration: const Duration(milliseconds: 800),
          curve: Curves.easeInOutCubic,
        );
      }
    });
  }

  void _onSeasonChanged(String? newId) {
    if (newId == null || newId == _selectedSeasonId) return;
    setState(() => _selectedSeasonId = newId);
    unawaited(_loadSeasonEpisodes(newId));
  }

  /// Season number of the season currently selected in the list.
  ///
  /// Falls back to the option position when a label carries no digit, so a
  /// single-season show always resolves to 1 instead of leaving the mirror to
  /// guess and serve season 1 for every season.
  int? get _seasonNumber {
    final seasons = widget.details.seasons;
    final id = _selectedSeasonId ?? (seasons.isEmpty ? null : seasons.first.id);
    if (id == null) return null;

    for (var i = 0; i < seasons.length; i++) {
      if (seasons[i].id != id) continue;
      return MirrorStreamService.seasonNumberForLabel(seasons[i].name, i);
    }
    return null;
  }

  void _openWatchLink(Episode episode) {
    final url = episode.watchUrl;
    final episodeTitle = episode.title;
    final decodedUrl = MirrorStreamService.decodeUrlSafely(
      url,
    ).replaceAll(RegExp(r'[-–_]'), ' ');
    final markers = MirrorStreamService.parseEpisodeMarkers(
      '$episodeTitle $decodedUrl',
    );
    // Shooflive parses these markers before cleaning episode labels. Prefer
    // that metadata so the player saves the same episode identity used by its
    // card, even when the cleaned title or URL has no visible episode number.
    final episodeNumber = episode.episodeNumber ?? markers.episode;
    final season = episode.seasonNumber ?? _seasonNumber ?? markers.season;
    final uri = Uri.tryParse(url);
    if (widget.details.source == ContentSource.shooflive ||
        (uri != null && ShoofliveService.isShoofliveUrl(uri))) {
      Navigator.push(
        context,
        CupertinoPageRoute(
          builder: (_) => ShooflivePlayerPage(
            service: widget.service,
            episodeUrl: url,
            title: widget.details.title,
            episodeTitle: episodeTitle,
            posterUrl: widget.details.imageUrl,
            season: season,
            episode: episodeNumber,
            seasonEpisodes: List.unmodifiable(_currentEpisodes),
            shoofliveService: widget.service.shooflive,
          ),
        ),
      );
      return;
    }
    // The selected season in the list is authoritative when episode markup
    // omits it; episode metadata from the parser is still preferred when set.
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => VideoPlayerPage(
          service: widget.service,
          watchUrl: url,
          title: widget.details.title,
          subtitle: episodeTitle,
          posterUrl: widget.details.imageUrl,
          dataType: widget.details.isSeries ? 'series' : 'movie',
          season: season,
          episode: episodeNumber,
          seasonEpisodes: List.unmodifiable(_currentEpisodes),
        ),
      ),
    );
  }

  static String? _watchIdentity(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final uri = Uri.tryParse(value.trim());
    if (uri == null || uri.path.isEmpty) return null;
    final keys = uri.queryParameters.keys.toList()..sort();
    return Uri(
      path: uri.path.startsWith('/') ? uri.path : '/${uri.path}',
      queryParameters: {for (final key in keys) key: uri.queryParameters[key]!},
    ).toString();
  }

  static bool _sameEpisodeUrl(String? left, String? right) {
    final leftIdentity = _watchIdentity(left);
    return leftIdentity != null && leftIdentity == _watchIdentity(right);
  }

  static bool _entryMatchesEpisode(
    ResumeEntry entry,
    Episode episode,
    int? episodeNumber,
    int? seasonNumber,
  ) {
    // URL identity is the most reliable key for Shooflive: its catalogue can
    // omit markers from cleaned labels even though playback stored the URL.
    if (_sameEpisodeUrl(entry.watchUrl, episode.watchUrl)) return true;
    if (episodeNumber == null || entry.episode != episodeNumber) return false;
    return entry.season == null ||
        seasonNumber == null ||
        entry.season == seasonNumber;
  }

  // Kept for when downloads ship; the list shows a disabled icon for now.
  // ignore: unused_element
  void _startDownloadFlow(Episode ep) async {
    if (_loadingDownloads.contains(ep.watchUrl)) return;

    setState(() {
      _loadingDownloads.add(ep.watchUrl);
    });

    try {
      final data = await widget.service.fetchWatchPageData(ep.watchUrl);
      if (!mounted) return;

      final options = data?.downloadOptions;
      if (options == null || options.isEmpty) {
        if (!mounted) return;
        TopNotification.show(
          context,
          message: 'عذراً، لا تتوفر روابط تحميل لهذه الحلقة',
          type: NotificationType.warning,
        );
        return;
      }

      if (options.length == 1) {
        _enqueueDownload(ep, options.first, data!);
      } else {
        _showDownloadSelector(ep, options, data!);
      }
    } catch (e) {
      if (!mounted) return;
      TopNotification.show(
        context,
        message: 'حدث خطأ أثناء جلب روابط التحميل',
        type: NotificationType.error,
      );
    } finally {
      if (mounted) {
        setState(() {
          _loadingDownloads.remove(ep.watchUrl);
        });
      }
    }
  }

  void _enqueueDownload(Episode ep, DownloadOption opt, WatchPageData data) {
    DownloadManager().startDownload(
      id: ep.watchUrl,
      title: widget.details.title,
      subtitle: ep.title,
      qualityLabel: opt.qualityLabel,
      downloadUrl: opt.downloadUrl,
      posterUrl: widget.details.imageUrl.isNotEmpty
          ? widget.details.imageUrl
          : (data.posterUrl ?? ''),
      fileName: opt.fileName,
    );
    TopNotification.show(
      context,
      message: 'بدأ التحميل... يمكنك المتابعة في شاشة التحميلات',
      type: NotificationType.success,
      actionLabel: 'التحميلات',
      onAction: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const DownloadsPage()),
        );
      },
    );
  }

  void _showDownloadSelector(
    Episode ep,
    List<DownloadOption> options,
    WatchPageData data,
  ) {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    Navigator.push(
      context,
      PageRouteBuilder(
        opaque: false,
        pageBuilder: (context, animation, secondaryAnimation) => GestureDetector(
          onTap: () => Navigator.pop(context),
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: SizedBox(
              width: double.infinity,
              height: double.infinity,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
                child: Center(
                  child: GestureDetector(
                    onTap:
                        () {}, // Stop propagation to prevent closing card on inner taps
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 24),
                      constraints: BoxConstraints(
                        maxWidth: isLandscape
                            ? 340.0
                            : (context.isPhone ? 340.0 : 460.0),
                        maxHeight: MediaQuery.of(context).size.height * 0.75,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1C1C1E),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.1),
                          width: 1.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.5),
                            blurRadius: 20,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Stack(
                          children: [
                            // Content
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const SizedBox(height: 18),
                                  Text(
                                    'اختر جودة التحميل',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: isLandscape ? 16.0 : 18.0,
                                      fontWeight: FontWeight.bold,
                                      fontFamily: 'ThmanyahSans',
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Flexible(
                                    child: SingleChildScrollView(
                                      physics: const BouncingScrollPhysics(),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          ...options.map((opt) {
                                            return Container(
                                              width: double.infinity,
                                              margin:
                                                  const EdgeInsets.symmetric(
                                                    vertical: 3.5,
                                                  ),
                                              child: InkWell(
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                                onTap: () {
                                                  Navigator.pop(context);
                                                  _enqueueDownload(
                                                    ep,
                                                    opt,
                                                    data,
                                                  );
                                                },
                                                child: Builder(
                                                  builder: (context) {
                                                    var displayLabel =
                                                        opt.qualityLabel;
                                                    String? displaySize =
                                                        opt.fileSizeText;

                                                    if (displaySize == null) {
                                                      final sizeMatch = RegExp(
                                                        r'''(?:KB|MB|GB|TB)\s*\d+(?:\.\d+)?|\d+(?:\.\d+)?\s*(?:KB|MB|GB|TB)''',
                                                        caseSensitive: false,
                                                      ).firstMatch(displayLabel);

                                                      if (sizeMatch != null) {
                                                        displaySize = sizeMatch
                                                            .group(0);
                                                        displayLabel =
                                                            displayLabel
                                                                .replaceFirst(
                                                                  sizeMatch
                                                                      .group(
                                                                        0,
                                                                      )!,
                                                                  '',
                                                                )
                                                                .trim();
                                                        displayLabel =
                                                            displayLabel
                                                                .replaceAll(
                                                                  RegExp(
                                                                    r'\(\s*\)',
                                                                  ),
                                                                  '',
                                                                )
                                                                .trim();
                                                        displayLabel =
                                                            displayLabel
                                                                .replaceAll(
                                                                  RegExp(
                                                                    r'\[\s*\]',
                                                                  ),
                                                                  '',
                                                                )
                                                                .trim();
                                                        displayLabel =
                                                            displayLabel
                                                                .replaceAll(
                                                                  RegExp(
                                                                    r'\s*-\s*$',
                                                                  ),
                                                                  '',
                                                                )
                                                                .trim();
                                                      }
                                                    }

                                                    if (displaySize != null) {
                                                      final trimmed =
                                                          displaySize.trim();
                                                      final numMatch = RegExp(
                                                        r'(\d+(?:\.\d+)?)',
                                                      ).firstMatch(trimmed);
                                                      final unitMatch = RegExp(
                                                        r'(KB|MB|GB|TB)',
                                                        caseSensitive: false,
                                                      ).firstMatch(trimmed);

                                                      if (numMatch != null &&
                                                          unitMatch != null) {
                                                        final numVal =
                                                            double.tryParse(
                                                              numMatch.group(
                                                                1,
                                                              )!,
                                                            );
                                                        final unit = unitMatch
                                                            .group(1)!
                                                            .toUpperCase();
                                                        if (numVal != null) {
                                                          if (unit == 'GB' ||
                                                              unit == 'TB') {
                                                            displaySize =
                                                                '${numVal.toStringAsFixed(1)} $unit';
                                                          } else {
                                                            displaySize =
                                                                '${numVal.round()} $unit';
                                                          }
                                                        }
                                                      }
                                                    }

                                                    return Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            vertical: 7.5,
                                                            horizontal: 12,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: Colors.white
                                                            .withValues(
                                                              alpha: 0.05,
                                                            ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              10,
                                                            ),
                                                        border: Border.all(
                                                          color: Colors.white
                                                              .withValues(
                                                                alpha: 0.08,
                                                              ),
                                                        ),
                                                      ),
                                                      child: Row(
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .center,
                                                        children: [
                                                          const Icon(
                                                            CupertinoIcons
                                                                .cloud_download,
                                                            color:
                                                                Colors.white70,
                                                            size: 16,
                                                          ),
                                                          const SizedBox(
                                                            width: 8,
                                                          ),
                                                          Expanded(
                                                            child: Text(
                                                              displayLabel,
                                                              textAlign:
                                                                  TextAlign
                                                                      .right,
                                                              style: const TextStyle(
                                                                color: Colors
                                                                    .white,
                                                                fontSize: 14.5,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                                fontFamily:
                                                                    'ThmanyahSans',
                                                              ),
                                                            ),
                                                          ),
                                                          if (displaySize !=
                                                              null) ...[
                                                            const SizedBox(
                                                              width: 8,
                                                            ),
                                                            Container(
                                                              padding:
                                                                  const EdgeInsets.symmetric(
                                                                    horizontal:
                                                                        8,
                                                                    vertical: 3,
                                                                  ),
                                                              decoration: BoxDecoration(
                                                                color: Colors
                                                                    .white
                                                                    .withValues(
                                                                      alpha:
                                                                          0.08,
                                                                    ),
                                                                borderRadius:
                                                                    BorderRadius.circular(
                                                                      99,
                                                                    ),
                                                                border: Border.all(
                                                                  color: Colors
                                                                      .white
                                                                      .withValues(
                                                                        alpha:
                                                                            0.15,
                                                                      ),
                                                                  width: 1.0,
                                                                ),
                                                              ),
                                                              child: Row(
                                                                mainAxisSize:
                                                                    MainAxisSize
                                                                        .min,
                                                                textDirection:
                                                                    TextDirection
                                                                        .ltr,
                                                                children: [
                                                                  const Icon(
                                                                    CupertinoIcons
                                                                        .arrow_down_to_line_alt,
                                                                    color: Colors
                                                                        .white70,
                                                                    size: 11,
                                                                  ),
                                                                  const SizedBox(
                                                                    width: 4,
                                                                  ),
                                                                  Text(
                                                                    displaySize,
                                                                    textDirection:
                                                                        TextDirection
                                                                            .ltr,
                                                                    style: const TextStyle(
                                                                      color: Colors
                                                                          .white70,
                                                                      fontSize:
                                                                          9.5,
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .bold,
                                                                      fontFamily:
                                                                          'ThmanyahSans',
                                                                    ),
                                                                  ),
                                                                ],
                                                              ),
                                                            ),
                                                          ],
                                                        ],
                                                      ),
                                                    );
                                                  },
                                                ),
                                              ),
                                            );
                                          }),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                ],
                              ),
                            ),

                            // Close button inside the card itself!
                            Positioned(
                              top: 6,
                              right: 6,
                              child: IconButton(
                                onPressed: () => Navigator.pop(context),
                                icon: Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.1),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    CupertinoIcons.xmark,
                                    color: Colors.white,
                                    size: 14,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  String _getSelectedSeasonName() {
    if (_selectedSeasonId == null || widget.details.seasons.isEmpty) {
      return 'اختر الموسم';
    }
    final season = widget.details.seasons.firstWhere(
      (s) => s.id == _selectedSeasonId,
      orElse: () => widget.details.seasons.first,
    );
    return season.name;
  }

  void _showSeasonPicker(BuildContext context) {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    Navigator.push(
      context,
      PageRouteBuilder(
        opaque: false,
        pageBuilder: (context, animation, secondaryAnimation) => GestureDetector(
          onTap: () => Navigator.pop(context),
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: SizedBox(
              width: double.infinity,
              height: double.infinity,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
                child: Center(
                  child: GestureDetector(
                    onTap: () {}, // Stop propagation
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 24),
                      constraints: BoxConstraints(
                        maxWidth: isLandscape
                            ? 340.0
                            : (context.isPhone ? 340.0 : 460.0),
                        maxHeight: MediaQuery.of(context).size.height * 0.75,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1C1C1E),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.1),
                          width: 1.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.5),
                            blurRadius: 20,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Stack(
                          children: [
                            // Content
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const SizedBox(height: 18),
                                  Text(
                                    'اختر الموسم',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: isLandscape ? 16.0 : 18.0,
                                      fontWeight: FontWeight.bold,
                                      fontFamily: 'ThmanyahSans',
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Flexible(
                                    child: SingleChildScrollView(
                                      physics: const BouncingScrollPhysics(),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          ...widget.details.seasons.map((
                                            season,
                                          ) {
                                            final isSelected =
                                                _selectedSeasonId == season.id;
                                            return Container(
                                              width: double.infinity,
                                              margin:
                                                  const EdgeInsets.symmetric(
                                                    vertical: 3.5,
                                                  ),
                                              child: InkWell(
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                                onTap: () {
                                                  Navigator.pop(context);
                                                  _onSeasonChanged(season.id);
                                                },
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        vertical: 12.0,
                                                        horizontal: 14,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: isSelected
                                                        ? Colors.white
                                                              .withValues(
                                                                alpha: 0.1,
                                                              )
                                                        : Colors.white
                                                              .withValues(
                                                                alpha: 0.03,
                                                              ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          10,
                                                        ),
                                                    border: Border.all(
                                                      color: isSelected
                                                          ? Colors.white
                                                                .withValues(
                                                                  alpha: 0.25,
                                                                )
                                                          : Colors.white
                                                                .withValues(
                                                                  alpha: 0.06,
                                                                ),
                                                    ),
                                                  ),
                                                  child: Row(
                                                    children: [
                                                      Expanded(
                                                        child: Text(
                                                          season.name,
                                                          textAlign:
                                                              TextAlign.right,
                                                          style: TextStyle(
                                                            color: isSelected
                                                                ? Colors.white
                                                                : Colors
                                                                      .white70,
                                                            fontSize: 14.5,
                                                            fontWeight:
                                                                isSelected
                                                                ? FontWeight
                                                                      .bold
                                                                : FontWeight
                                                                      .normal,
                                                            fontFamily:
                                                                'ThmanyahSans',
                                                          ),
                                                        ),
                                                      ),
                                                      if (_viewCountFor(
                                                            season,
                                                            widget
                                                                .details
                                                                .seasons
                                                                .indexOf(
                                                                  season,
                                                                ),
                                                          )
                                                          case final viewCount?) ...[
                                                        const SizedBox(
                                                          width: 8,
                                                        ),
                                                        Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            const Icon(
                                                              CupertinoIcons
                                                                  .eye,
                                                              color: Colors
                                                                  .white54,
                                                              size: 13,
                                                            ),
                                                            const SizedBox(
                                                              width: 4,
                                                            ),
                                                            Text(
                                                              _formatViewCount(
                                                                viewCount,
                                                              ),
                                                              style: const TextStyle(
                                                                color: Colors
                                                                    .white70,
                                                                fontSize: 11.5,
                                                                fontFamily:
                                                                    'ThmanyahSans',
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ],
                                                      if (isSelected) ...[
                                                        const SizedBox(
                                                          width: 8,
                                                        ),
                                                        const Icon(
                                                          CupertinoIcons
                                                              .checkmark_alt_circle_fill,
                                                          color: Colors.white,
                                                          size: 17,
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            );
                                          }),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                ],
                              ),
                            ),

                            // Close button inside the card itself!
                            Positioned(
                              top: 6,
                              right: 6,
                              child: IconButton(
                                onPressed: () => Navigator.pop(context),
                                icon: Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.1),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    CupertinoIcons.xmark,
                                    color: Colors.white,
                                    size: 14,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Spacing above the whole episodes section
        const SizedBox(height: 4),

        // Seasons Selector - Apple TV Style (aligned right)
        if (widget.details.seasons.isNotEmpty)
          Builder(
            builder: (context) {
              final isLandscape =
                  MediaQuery.of(context).orientation == Orientation.landscape;
              return Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 2,
                  ), // Vertical breathing room
                  child: GestureDetector(
                    onTap: () => _showSeasonPicker(context),
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: isLandscape ? 10.0 : 12.0,
                        vertical: isLandscape ? 6.0 : 8.0,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2C2C2E),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _getSelectedSeasonName(),
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: isLandscape ? 11.5 : 12.0,
                              fontWeight: FontWeight.bold,
                              fontFamily: 'ThmanyahSans',
                            ),
                          ),
                          if (_selectedSeasonViewCount
                              case final viewCount?) ...[
                            const SizedBox(width: 8),
                            const Icon(
                              CupertinoIcons.eye,
                              color: Colors.white70,
                              size: 13,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _formatViewCount(viewCount),
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                                fontFamily: 'ThmanyahSans',
                              ),
                            ),
                          ],
                          SizedBox(width: isLandscape ? 6.0 : 8.0),
                          Icon(
                            CupertinoIcons.chevron_down,
                            color: Colors.white,
                            size: isLandscape ? 12.0 : 14.0,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          )
        else
          // Fallback label when no seasons detected
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF2C2C2E),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'الحلقات',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ),

        // Spacing between season selector and episodes
        const SizedBox(height: 12),
        // Episodes List - Apple TV Style (in scrollable container)
        if (_isLoadingEpisodes)
          const SizedBox(
            height: 250,
            child: Center(child: AppLoader(size: AppLoader.medium)),
          )
        else if (_currentEpisodes.isEmpty)
          _buildEmptyEpisodesState()
        else
          Builder(
            builder: (context) {
              // Size the list to its content instead of a fixed 550 px box: a
              // five-episode season had a huge empty area under the rows.
              final rowExtent =
                  AppSizes.responsiveValue(context, 78.0, 92.0, 104.0) + 16;
              final desired = _currentEpisodes.length * rowExtent + 20;
              final cap = AppSizes.responsiveValue(
                context,
                470.0,
                560.0,
                640.0,
              );
              return Container(
                height: desired.clamp(160.0, cap),
                decoration: BoxDecoration(
                  color: const Color(0xFF1C1C1E).withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.05),
                  ),
                ),
                child: ListView.separated(
                  controller: _scrollController,
                  padding: const EdgeInsets.all(10),
                  itemCount: _currentEpisodes.length,
                  separatorBuilder: (c, i) => Divider(
                    color: Colors.white.withValues(alpha: 0.06),
                    height: 8,
                  ),
                  itemBuilder: (context, index) {
                    final ep = _currentEpisodes[index];
                    return _buildEpisodeCard(ep);
                  },
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildEmptyEpisodesState() {
    final isUpcoming =
        widget.movie.isUpcoming ||
        (widget.details.status?.contains('قريب') ?? false);
    if (!isUpcoming) {
      return const SizedBox(
        height: 100,
        child: Center(
          child: Text(
            'لا توجد حلقات',
            style: TextStyle(color: CupertinoColors.systemGrey, fontSize: 15),
          ),
        ),
      );
    }

    return Container(
      key: const ValueKey('upcoming-episodes-empty-state'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              CupertinoIcons.clock,
              color: AppColors.primary,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'قريبًا',
                  style: TextStyle(
                    color: AppColors.primary,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'ستتوفر الحلقات عند طرحها.',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    height: 1.4,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEpisodeCard(Episode ep) {
    // Shooflive preserves this explicit prefix for preview-only episode cards.
    // Do not infer an advertisement from a URL or a thumbnail: playable
    // episodes can contain unrelated promotional text.
    final isAdvertisement =
        ep.source == ContentSource.shooflive &&
        RegExp(r'^إعلان(?:\s|$)').hasMatch(ep.title.trim());
    final isHighlighted = _matchesHighlight(ep.watchUrl);
    final resume = widget.resumeEntry;
    final decodedUrl = MirrorStreamService.decodeUrlSafely(
      ep.watchUrl,
    ).replaceAll(RegExp(r'[-–_]'), ' ');
    final epNumber =
        ep.episodeNumber ??
        MirrorStreamService.parseEpisodeMarkers(ep.title).episode ??
        MirrorStreamService.parseEpisodeMarkers(decodedUrl).episode;
    final seasonNumber = ep.seasonNumber ?? _seasonNumber;
    final showResumeBadge =
        !isAdvertisement &&
        resume != null &&
        _entryMatchesEpisode(resume, ep, epNumber, seasonNumber);
    final isFinished =
        !isAdvertisement &&
        widget.finishedEntries.any(
          (entry) => _entryMatchesEpisode(entry, ep, epNumber, seasonNumber),
        );

    return Container(
      decoration: isHighlighted
          ? BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.55),
                width: 1,
              ),
              borderRadius: BorderRadius.circular(10),
            )
          : null,
      padding: EdgeInsets.all(isHighlighted ? 4 : 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: isAdvertisement ? null : () => _openWatchLink(ep),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            children: [
              // Thumbnail — the first child of an RTL row, so it sits right.
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: AppSizes.responsiveValue(context, 118.0, 150.0, 172.0),
                  height: AppSizes.responsiveValue(context, 66.0, 84.0, 96.0),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (ep.imageUrl != null && ep.imageUrl!.isNotEmpty)
                        AppCachedImage(
                          imageUrl: ep.imageUrl!,
                          fit: BoxFit.cover,
                          alignment: Alignment.topCenter,
                          placeholder: const ColoredBox(
                            color: Color(0xFF1C1C1E),
                          ),
                          errorWidget: const ColoredBox(
                            color: Color(0xFF1C1C1E),
                          ),
                        )
                      else
                        const ColoredBox(color: Color(0xFF1C1C1E)),
                      if (!isAdvertisement)
                        Center(
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.92),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              CupertinoIcons.play_fill,
                              color: Colors.black,
                              size: 15,
                            ),
                          ),
                        ),
                      // Preview-only announcements are clearly identified on
                      // the artwork and cannot be mistaken for playable video.
                      if (isAdvertisement)
                        Positioned(
                          top: 4,
                          right: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.primary,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'إعلان',
                              style: TextStyle(
                                color: Colors.black,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                fontFamily: 'ThmanyahSans',
                              ),
                            ),
                          ),
                        ),
                      // «أكمل» sits on the top-right corner of the artwork.
                      if (showResumeBadge && !isAdvertisement)
                        Positioned(
                          top: 4,
                          right: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.primary,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'أكمل',
                              style: TextStyle(
                                color: Colors.black,
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                fontFamily: 'ThmanyahSans',
                              ),
                            ),
                          ),
                        ),
                      if (ep.duration != null && ep.duration!.isNotEmpty)
                        Positioned(
                          bottom: 4,
                          right: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              ep.duration!,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // Episode number and its state. «تمت المشاهدة» uses a compact
              // checkmark under the number so the row reads at a glance.
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      ep.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: CupertinoColors.white,
                        fontSize: AppSizes.responsiveValue(context, 15, 17, 18),
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                        fontFamily: 'ThmanyahSans',
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isFinished) ...[
                          const Icon(
                            CupertinoIcons.checkmark_seal_fill,
                            color: AppColors.primary,
                            size: 14,
                          ),
                          const SizedBox(width: 4),
                          const Text(
                            'تمت المشاهدة',
                            style: TextStyle(
                              color: AppColors.primary,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              fontFamily: 'ThmanyahSans',
                            ),
                          ),
                        ] else if (ep.duration != null &&
                            ep.duration!.isNotEmpty)
                          Text(
                            ep.duration!,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.45),
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              // Announcements are preview cards, not downloadable episodes.
              if (!isAdvertisement)
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 8.0),
                  onPressed: () {
                    TopNotification.show(
                      context,
                      title: 'التحميلات',
                      message: 'ميزة التحميل غير متاحة حاليًا.',
                      type: NotificationType.info,
                    );
                  },
                  child: Icon(
                    CupertinoIcons.cloud_download,
                    color: Colors.white.withValues(alpha: 0.3),
                    size: 22,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
