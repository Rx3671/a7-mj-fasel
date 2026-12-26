import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/features/details/details_page.dart';
import 'package:fasel_plus/features/player/video_player_page.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/core/widgets/responsive_widgets.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';

class SharedMovieCard extends StatefulWidget {
  final Movie movie;
  final FaselService service;
  final UserProfile? profile;
  final double? customWidth;
  final double? customHeight;
  final VoidCallback? onRemove;
  final bool showTitleOverlay;

  /// عند تفعيله يفتح المشغل مباشرةً بدلاً من صفحة التفاصيل
  final bool forcePlayer;

  /// Frame ratio of the underlying [PosterCard].
  ///
  /// Row cards pass [AppSizes.rowPosterAspectRatio]; the browse grid keeps the
  /// default. Without this the card always drew at the grid ratio and ignored
  /// the height the row asked for.
  final double? ratio;

  const SharedMovieCard({
    super.key,
    required this.movie,
    required this.service,
    this.profile,
    this.customWidth,
    this.customHeight,
    this.onRemove,
    this.showTitleOverlay = false,
    this.forcePlayer = false,
    this.ratio,
  });

  /// Strips season/episode suffixes from series titles.
  /// "Series Name - الموسم 2 - الحلقة 5" → "Series Name"
  static String cleanSeriesTitle(String title) {
    var cleaned = title.replaceAll(RegExp(r'\s*[-–]\s*الموسم.*'), '');
    cleaned = cleaned.replaceAll(RegExp(r'\s*[-–]\s*(الحلقة|الحلقه).*'), '');
    cleaned = cleaned.replaceAll(
      RegExp(r'\s*[-–]\s*Season\s*\d+.*', caseSensitive: false),
      '',
    );
    return cleaned.trim().isEmpty ? title : cleaned.trim();
  }

  /// Keep the selected episode's labels intact when opening weekly/recent rows.
  /// Cleaning the title here used to discard the only season/episode markers
  /// before the mirror resolver had a chance to read them.
  static VideoPlayerPage playerFor({
    required Movie movie,
    required FaselService service,
    String? posterUrl,
  }) {
    final markers = MirrorStreamService.parseEpisodeMarkers(
      '${movie.title} ${movie.dataEpisode ?? ''}',
    );
    return VideoPlayerPage(
      service: service,
      watchUrl: movie.contentUrl,
      title: movie.title,
      subtitle: movie.dataEpisode,
      season: markers.season,
      episode: markers.episode,
      posterUrl: posterUrl ?? movie.imageUrl,
      dataType: movie.dataType,
      fallbackMovie: movie,
    );
  }

  @override
  State<SharedMovieCard> createState() => _SharedMovieCardState();
}

class _SharedMovieCardState extends State<SharedMovieCard> {
  late String _imageUrl;
  static final Map<String, String> _resolvedPosterCache = {};

  @override
  void initState() {
    super.initState();
    _imageUrl = widget.movie.imageUrl;
    _resolvePoster();
  }

  @override
  void didUpdateWidget(covariant SharedMovieCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.movie.imageUrl != oldWidget.movie.imageUrl) {
      _imageUrl = widget.movie.imageUrl;
      _resolvePoster();
    }
  }

  bool _isPlaceholder(String url) {
    if (url.isEmpty) return true;
    final lower = url.toLowerCase();
    return lower.contains('no-image') ||
        lower.contains('placeholder') ||
        lower.contains('default');
  }

  Future<void> _resolvePoster() async {
    if (!_isPlaceholder(_imageUrl) ||
        widget.movie.source == ContentSource.shooflive) {
      return;
    }

    final cleanTitle = SharedMovieCard.cleanSeriesTitle(widget.movie.title);

    // Check static memory cache
    if (_resolvedPosterCache.containsKey(cleanTitle)) {
      if (mounted) {
        setState(() {
          _imageUrl = _resolvedPosterCache[cleanTitle]!;
        });
      }
      return;
    }

    try {
      final results = await widget.service.search(cleanTitle);
      if (results.isNotEmpty) {
        final matched = results.firstWhere(
          (m) => !_isPlaceholder(m.imageUrl),
          orElse: () => results.first,
        );
        if (!_isPlaceholder(matched.imageUrl)) {
          _resolvedPosterCache[cleanTitle] = matched.imageUrl;
          if (mounted) {
            setState(() {
              _imageUrl = matched.imageUrl;
            });
          }
        }
      }
    } catch (e) {
      debugPrint('Error smart-resolving poster for $cleanTitle: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    // Optional remove button overlay
    Widget? removeButton;
    if (widget.onRemove != null) {
      removeButton = GestureDetector(
        onTap: () async {
          final success = await widget.service.removeMovieFromHistory(
            widget.movie,
          );
          if (success && widget.onRemove != null) {
            widget.onRemove!();
          } else if (!success && context.mounted) {
            TopNotification.show(
              context,
              message: 'تعذّرت إزالة العنوان من سجل المشاهدة.',
              type: NotificationType.error,
            );
          }
        },
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.6),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            CupertinoIcons.clear,
            color: Colors.white,
            size: 16,
          ),
        ),
      );
    }

    // Determine subtitle if applicable
    String? subtitleText;
    if (widget.showTitleOverlay) {
      if (widget.movie.dataType == 'series' ||
          widget.movie.dataType == 'anime') {
        subtitleText = widget.movie.dataEpisode;
      } else {
        // Fallback for films or elements that show metadata in details
        subtitleText = widget.movie.dataEpisode;
      }
    }

    // Calculate width when sizing constraint exists (e.g. inside horizontal lists)
    final isShooflive = widget.movie.source == ContentSource.shooflive;
    final double? targetWidth =
        widget.customWidth ??
        (widget.customHeight != null
            ? isShooflive
                  ? widget.customHeight! * PosterCard.landscapeAspectRatio
                  : widget.customHeight! / AppSizes.posterAspectRatio
            : null);

    Widget card = PosterCard(
      imageUrl: _imageUrl,
      title: widget
          .movie
          .title, // Pass raw title to let PosterCard handle smart badges
      subtitle: subtitleText,
      showTitle: widget.showTitleOverlay,
      ratio: widget.ratio ?? AppSizes.posterAspectRatio,
      landscapeArtwork: isShooflive,
      landscapeFit: isShooflive ? BoxFit.fill : BoxFit.cover,
      resumePercentage: widget.movie.resumePercentage,
      overlayButton: removeButton,
      onTap: () {
        final url = widget.movie.contentUrl;
        final uri = Uri.tryParse(
          url.startsWith('http') ? url : 'https://x.com$url',
        );
        final hasPlayback = url.contains('playback=');
        final hasEpisodeId =
            uri?.queryParameters.containsKey('episode_id') ?? false;
        final isWatchUrl = url.contains('/watch/');

        final shouldPlayDirectly =
            widget.forcePlayer ||
            (isWatchUrl && hasPlayback) ||
            (isWatchUrl && hasEpisodeId);

        if (shouldPlayDirectly) {
          Navigator.push(
            context,
            CupertinoPageRoute(
              builder: (_) => SharedMovieCard.playerFor(
                movie: widget.movie,
                service: widget.service,
                posterUrl: _imageUrl,
              ),
            ),
          );
        } else {
          Navigator.push(
            context,
            CupertinoPageRoute(
              builder: (_) => ContentDetailsPage(
                service: widget.service,
                movie: widget.movie,
                profile: widget.profile,
                enableAutoScroll:
                    widget.showTitleOverlay ||
                    widget.forcePlayer ||
                    (widget.movie.resumePercentage != null &&
                        widget.movie.resumePercentage! > 0),
              ),
            ),
          );
        }
      },
    );

    if (targetWidth != null) {
      card = SizedBox(width: targetWidth, child: card);
    }

    return card;
  }
}
