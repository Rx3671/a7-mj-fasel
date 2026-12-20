import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/features/details/details_page.dart';
import 'package:fasel_plus/features/player/video_player_page.dart';
import 'package:fasel_plus/features/player/shooflive_player_page.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/shimmer_loader.dart';

/// Landscape "Continue Watching" card — matches the design reference:
/// - 16:9 thumbnail image with golden progress bar overlay
/// - Title + episode sub-label below the image
/// - Play icon alongside title
class ContinueWatchingCard extends StatelessWidget {
  final Movie movie;
  final FaselService service;
  final UserProfile? profile;
  final ResumeEntry? resume;

  /// Deletes this entry from the continue-watching list (shown as the X on the
  /// thumbnail). Null hides the button.
  final Future<void> Function()? onRemove;

  /// Card width (height = width / 16 * 9)
  final double width;

  static String _cleanTitle(String title) {
    var t = title.replaceAll(RegExp(r'\s*[-–]\s*الموسم.*'), '');
    t = t.replaceAll(RegExp(r'\s*[-–]\s*(الحلقة|الحلقه).*'), '');
    t = t.replaceAll(
      RegExp(r'\s*[-–]\s*Season\s*\d+.*', caseSensitive: false),
      '',
    );
    return t.trim().isEmpty ? title : t.trim();
  }

  /// Extracts episode info from the title when [dataEpisode] is null.
  /// e.g. "Black Sails - الموسم 2 الحلقة 5" → "الموسم 2 · الحلقة 5"
  static String? _extractEpisodeLabel(String rawTitle, String? dataEpisode) {
    // Prefer explicit field first
    if (dataEpisode != null && dataEpisode.trim().isNotEmpty) {
      return dataEpisode.trim();
    }

    // Try to extract from title: supports patterns like
    //   "- الموسم 2 الحلقة 5"  or  "- Season 2 Episode 5"
    final arabicMatch = RegExp(
      r'الموسم\s*(\d+).*?(الحلقة|الحلقه)\s*(\d+)',
      caseSensitive: false,
    ).firstMatch(rawTitle);
    if (arabicMatch != null) {
      final season = arabicMatch.group(1)!;
      final episode = arabicMatch.group(3)!;
      return 'الموسم $season · الحلقة $episode';
    }

    // English: Season X Episode Y / SX EY
    final engMatch = RegExp(
      r'(?:Season|S)\s*(\d+).*?(?:Episode|E)\s*(\d+)',
      caseSensitive: false,
    ).firstMatch(rawTitle);
    if (engMatch != null) {
      final s = engMatch.group(1)!;
      final e = engMatch.group(2)!;
      return 'S$s E$e';
    }

    return null;
  }

  const ContinueWatchingCard({
    super.key,
    required this.movie,
    required this.service,
    required this.width,
    this.profile,
    this.resume,
    this.onRemove,
  });

  void _onTap(BuildContext context) {
    final url = resume?.watchUrl ?? movie.contentUrl;
    final hasPlayback = url.contains('playback=');
    final isWatchUrl = url.contains('/watch/');
    final uri = Uri.tryParse(
      url.startsWith('http') ? url : 'https://x.com$url',
    );
    final hasEpisodeId =
        uri?.queryParameters.containsKey('episode_id') ?? false;
    final isShooflive = uri != null && ShoofliveService.isShoofliveUrl(uri);
    final shouldPlay =
        (resume?.watchUrl?.isNotEmpty ?? false) ||
        isWatchUrl ||
        hasPlayback ||
        hasEpisodeId;

    if (shouldPlay && isShooflive) {
      final episode = resume?.episode;
      final season = resume?.season;
      Navigator.push(
        context,
        CupertinoPageRoute(
          builder: (_) => ShooflivePlayerPage(
            service: service,
            episodeUrl: url,
            title: resume?.title ?? _cleanTitle(movie.title),
            episodeTitle: episode == null
                ? (movie.dataEpisode ?? 'الحلقة')
                : '${season == null ? '' : 'الموسم $season · '}الحلقة $episode',
            posterUrl: resume?.posterUrl ?? movie.imageUrl,
            season: season,
            episode: episode,
          ),
        ),
      );
    } else if (shouldPlay) {
      Navigator.push(
        context,
        CupertinoPageRoute(
          builder: (_) => VideoPlayerPage(
            service: service,
            watchUrl: url,
            title: resume?.title ?? _cleanTitle(movie.title),
            subtitle: movie.dataEpisode,
            posterUrl: movie.imageUrl,
            dataType: movie.dataType,
            fallbackMovie: movie,
            season: resume?.season,
            episode: resume?.episode,
          ),
        ),
      );
    } else {
      Navigator.push(
        context,
        CupertinoPageRoute(
          builder: (_) => ContentDetailsPage(
            service: service,
            movie: movie,
            profile: profile,
            enableAutoScroll: true,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cardHeight = width / 16 * 9; // true 16:9
    final cleanTitle = _cleanTitle(movie.title);
    final episode = resume?.episode;
    final season = resume?.season;
    final episodeLabel = episode == null
        ? _extractEpisodeLabel(movie.title, movie.dataEpisode)
        : '${season == null ? '' : 'الموسم $season · '}الحلقة $episode';
    final progress = movie.resumePercentage ?? 0.0;

    return GestureDetector(
      onTap: () => _onTap(context),
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Thumbnail ─────────────────────────────────────────
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                children: [
                  // Image
                  SizedBox(
                    width: width,
                    height: cardHeight,
                    child: AppCachedImage(
                      imageUrl: movie.imageUrl,
                      // Fit the card frame instead of zoom-cropping the artwork.
                      fit: BoxFit.fill,
                    ),
                  ),

                  // Dark vignette at bottom for progress bar readability
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: Container(
                      height: cardHeight * 0.35,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.75),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),

                  // Remove from continue watching (and history) without
                  // opening the card.
                  if (onRemove != null)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: GestureDetector(
                        onTap: () => onRemove!(),
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.65),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            CupertinoIcons.xmark,
                            color: Colors.white,
                            size: 13,
                          ),
                        ),
                      ),
                    ),

                  // Progress bar
                  if (progress > 0)
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: ClipRRect(
                        borderRadius: const BorderRadius.only(
                          bottomLeft: Radius.circular(8),
                          bottomRight: Radius.circular(8),
                        ),
                        child: LinearProgressIndicator(
                          value: progress.clamp(0.0, 1.0),
                          backgroundColor: Colors.white24,
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            Color(0xFFFFC107), // gold
                          ),
                          minHeight: 3.5,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            const SizedBox(height: 7),

            // ── Title + episode info ───────────────────────────────
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Play icon
                const Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: Icon(
                    CupertinoIcons.play_circle_fill,
                    size: 16,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        cleanTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                        ),
                      ),
                      if (episodeLabel != null && episodeLabel.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          episodeLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Skeleton placeholder that matches ContinueWatchingCard layout
class ContinueWatchingCardSkeleton extends StatelessWidget {
  final double width;
  const ContinueWatchingCardSkeleton({super.key, required this.width});

  @override
  Widget build(BuildContext context) {
    final cardHeight = width / 16 * 9;
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ShimmerLoader(width: width, height: cardHeight, borderRadius: 8),
          const SizedBox(height: 7),
          ShimmerLoader(width: width * 0.70, height: 11, borderRadius: 4),
          const SizedBox(height: 4),
          ShimmerLoader(width: width * 0.45, height: 9, borderRadius: 4),
        ],
      ),
    );
  }
}
