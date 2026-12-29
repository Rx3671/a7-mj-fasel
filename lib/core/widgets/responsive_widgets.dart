import 'package:flutter/material.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/landscape_poster_art.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';

// Compiled once — poster titles are cleaned for every visible card, and these
// used to be recompiled on each build.
final RegExp _seasonSuffixRegex = RegExp(r'\s*[-–]\s*الموسم.*');
final RegExp _episodeSuffixRegex = RegExp(r'\s*[-–]\s*(الحلقة|الحلقه).*');
final RegExp _latinSeasonSuffixRegex = RegExp(
  r'\s*[-–]\s*Season\s*\d+.*',
  caseSensitive: false,
);
final RegExp _seriesTypePrefixRegex = RegExp(
  r'^\s*(?:مسلسل(?:ات)?|مسلسلة)'
  r'(?:\s+(?:تركي|تركية|تركيه|عربي|عربية|عربيه|آسيوي|آسيوية|اسيوي|اسيوية|'
  r'مدبلج|مدبلجة|مترجم|مترجمة|قصير|قصيرة)){0,2}\s*[:：-]?\s*',
  caseSensitive: false,
);
final RegExp _seriesTypeSuffixRegex = RegExp(
  r'[\s:：|•—–-]*(?:مسلسل(?:ات)?|مسلسلة)'
  r'(?:\s+(?:تركي|تركية|تركيه|عربي|عربية|عربيه|آسيوي|آسيوية|اسيوي|اسيوية|'
  r'مدبلج|مدبلجة|مترجم|مترجمة|قصير|قصيرة)){0,2}\s*$',
  caseSensitive: false,
);
final RegExp _seasonNumberRegex = RegExp(
  r'(?:الموسم|Season)\s*(\d+)',
  caseSensitive: false,
);
final RegExp _episodeNumberRegex = RegExp(
  r'(?:الحلقة|الحلقه|Episode|Ep)\s*(\d+)',
  caseSensitive: false,
);

/// ---------------------------------------------------------------------------
/// 1. POSTER CARD WIDGET
/// ---------------------------------------------------------------------------
/// A touch-optimized poster card displaying an image and a title.
/// - Aspect ratio is 1 : 1.45 — the artwork's own ratio — filled with BoxFit.cover.
/// - Uses a static bottom dark gradient overlaid directly with title text.
/// - Border radius of 4.0 with ClipRRect.
/// - Completely RTL compatible, utilizing directional alignments and paddings.
class PosterCard extends StatelessWidget {
  /// Code option: Change to true to globally display series/movie name titles( حلقات الاسبوعيه) on all posters across the app.
  static const bool forceShowTitlesGlobally = false;

  final String imageUrl;
  final String title;
  final String? subtitle;
  final double? resumePercentage;
  final Widget? overlayButton;
  final VoidCallback? onTap;
  final bool showTitle;
  final bool isUpcoming;

  /// Shooflive uses a real horizontal card rather than a portrait letterbox.
  final bool landscapeArtwork;

  /// Landscape catalogue artwork fills its card by default; callers may opt out.
  final BoxFit landscapeFit;

  static const double landscapeAspectRatio = 16 / 9;

  /// Frame ratio for this card.
  ///
  /// Home rows use a shorter frame than the browse grid, so the caller decides
  /// instead of one global constant forcing every surface to agree.
  final double ratio;

  const PosterCard({
    super.key,
    required this.imageUrl,
    required this.title,
    this.subtitle,
    this.resumePercentage,
    this.overlayButton,
    this.onTap,
    this.showTitle = false,
    this.isUpcoming = false,
    this.landscapeArtwork = false,
    this.landscapeFit = BoxFit.fill,
    this.ratio = AppSizes.posterAspectRatio,
  });

  static String cleanSeriesTitle(String title) {
    var cleaned = title.replaceAll(_seasonSuffixRegex, '');
    cleaned = cleaned.replaceAll(_episodeSuffixRegex, '');
    cleaned = cleaned.replaceAll(_latinSeasonSuffixRegex, '');
    for (var pass = 0; pass < 3; pass++) {
      final withoutSourceLabels = cleaned
          .replaceAll(_seriesTypePrefixRegex, '')
          .replaceAll(_seriesTypeSuffixRegex, '')
          .trim();
      if (withoutSourceLabels == cleaned) break;
      cleaned = withoutSourceLabels;
    }
    cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
    return cleaned.isEmpty ? title : cleaned;
  }

  static String? parseSeason(String title) {
    final match = _seasonNumberRegex.firstMatch(title);
    if (match != null) {
      return 'موسم ${match.group(1)}';
    }
    return null;
  }

  static String? parseEpisode(String title) {
    final match = _episodeNumberRegex.firstMatch(title);
    if (match != null) {
      return 'حلقة ${match.group(1)}';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final seasonStr = parseSeason(title);
    final episodeStr = parseEpisode(title);
    final cleanTitle = cleanSeriesTitle(title);
    return AspectRatio(
      aspectRatio: landscapeArtwork ? landscapeAspectRatio : ratio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(
          4.0,
        ), // Mandated border radius of 4.0
        child: GestureDetector(
          onTap: onTap,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final cardWidth = constraints.maxWidth;

              // Compute dynamic, adaptive spacing and typography based on card width
              final double badgePaddingH = (cardWidth * 0.035).clamp(3.0, 6.0);
              final double badgePaddingV = (cardWidth * 0.017).clamp(2.0, 3.5);
              final double badgeTop = (cardWidth * 0.04).clamp(4.0, 6.0);
              final double badgeSide = (cardWidth * 0.04).clamp(4.0, 6.0);
              // Season/episode badges were unreadable at 7 px on a phone card.
              final double badgeFontSize = (cardWidth * 0.07).clamp(9.0, 11.5);
              final double badgeRadius = (cardWidth * 0.03).clamp(2.0, 4.0);

              final double episodeTopPos = seasonStr != null
                  ? badgeTop + badgeFontSize + (badgePaddingV * 2) + 5.0
                  : badgeTop;
              final isContinueWatching =
                  resumePercentage != null && resumePercentage! > 0;
              final shouldShowTitle =
                  isContinueWatching || (showTitle && forceShowTitlesGlobally);

              return Stack(
                fit: StackFit.expand,
                children: [
                  // Shooflive artwork fills the horizontal card.
                  if (landscapeArtwork)
                    LandscapePosterArt(imageUrl: imageUrl, fit: landscapeFit)
                  else
                    ColoredBox(
                      color: AppColors.surface,
                      child: AppCachedImage(
                        imageUrl: imageUrl,
                        fit: BoxFit.cover,
                      ),
                    ),

                  if (isUpcoming)
                    Positioned(
                      top: badgeTop,
                      right: badgeSide,
                      child: Semantics(
                        label: 'قريبًا',
                        child: Container(
                          key: const ValueKey('poster-upcoming-badge'),
                          constraints: const BoxConstraints(maxWidth: 58),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: AppColors.primary.withValues(alpha: 0.38),
                              width: 0.7,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.18),
                                blurRadius: 4,
                                offset: const Offset(0, 1),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.access_time_rounded,
                                size: 9,
                                color: AppColors.primaryMuted,
                              ),
                              const SizedBox(width: 2),
                              Flexible(
                                child: Text(
                                  'قريبًا',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppColors.primary,
                                    fontSize: badgeFontSize
                                        .clamp(9.0, 10.0)
                                        .toDouble(),
                                    fontWeight: FontWeight.w700,
                                    fontFamily: 'ThmanyahSans',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  // Top-Left Season Mark
                  if (seasonStr != null)
                    Positioned(
                      top: badgeTop,
                      left: badgeSide,
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: badgePaddingH,
                          vertical: badgePaddingV,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(badgeRadius),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.15),
                            width: 0.5,
                          ),
                        ),
                        child: Text(
                          seasonStr,
                          style: TextStyle(
                            color: AppColors.primary, // Neutral emphasis
                            fontSize: badgeFontSize,
                            fontWeight: FontWeight.bold,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                      ),
                    ),
                  // Top-Left Episode Mark (under Season Mark if season is not null)
                  if (episodeStr != null)
                    Positioned(
                      top: episodeTopPos,
                      left: badgeSide,
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: badgePaddingH,
                          vertical: badgePaddingV,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(badgeRadius),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.15),
                            width: 0.5,
                          ),
                        ),
                        child: Text(
                          episodeStr,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: badgeFontSize,
                            fontWeight: FontWeight.bold,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                      ),
                    ),

                  // Static container at the bottom (touch-optimized, visible on all views, with black gradient)
                  if (shouldShowTitle ||
                      (subtitle != null && subtitle!.isNotEmpty) ||
                      (resumePercentage != null && resumePercentage! > 0))
                    Positioned.directional(
                      textDirection: Directionality.of(context),
                      start: 0.0,
                      end: 0.0,
                      bottom: 0.0,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.0),
                              Colors.black.withValues(alpha: 0.5),
                              Colors.black.withValues(alpha: 0.85),
                            ],
                          ),
                        ),
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          8.0,
                          24.0,
                          8.0,
                          8.0,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (shouldShowTitle && cleanTitle.isNotEmpty) ...[
                              Text(
                                cleanTitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.0,
                                  fontWeight: FontWeight.bold,
                                  height: 1.2,
                                ),
                              ),
                              if ((subtitle != null && subtitle!.isNotEmpty) ||
                                  (resumePercentage != null &&
                                      resumePercentage! > 0))
                                const SizedBox(height: 4.0),
                            ],
                            if (subtitle != null && subtitle!.isNotEmpty)
                              Text(
                                subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 10.0,
                                ),
                              ),
                            if (resumePercentage != null &&
                                resumePercentage! > 0) ...[
                              if ((shouldShowTitle && cleanTitle.isNotEmpty) ||
                                  (subtitle != null && subtitle!.isNotEmpty))
                                const SizedBox(height: 6.0),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(999.0),
                                child: LinearProgressIndicator(
                                  value: resumePercentage!,
                                  backgroundColor: Colors.white24,
                                  color: AppColors.primary, // Neutral emphasis
                                  minHeight: 3.0,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  // Optional action overlay buttons (positioned in top-right)
                  if (overlayButton != null)
                    Positioned(
                      top: badgeTop,
                      right: badgeSide,
                      child: overlayButton!,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// ---------------------------------------------------------------------------
/// 2. POSTER GRID SECTION WIDGET
/// ---------------------------------------------------------------------------
/// Responsive poster grid with compact gaps that stay bounded on wide screens.
class PosterGridSection extends StatelessWidget {
  final List<PosterGridItem> items;
  final bool shrinkWrap;
  final ScrollPhysics? physics;

  const PosterGridSection({
    super.key,
    required this.items,
    this.shrinkWrap = true,
    this.physics = const NeverScrollableScrollPhysics(),
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final spacing = (width / 60).clamp(6.0, 12.0).toDouble();
        final hPadding = width >= 1920
            ? 48.0
            : width >= 1440
            ? 36.0
            : width >= 600
            ? 18.0
            : 14.0;
        final landscapeOnly =
            items.isNotEmpty && items.every((item) => item.landscapeArtwork);
        final effectivePadding = landscapeOnly && width < 600 ? 20.0 : hPadding;
        final availableWidth = width - effectivePadding * 2;
        final targetWidth = landscapeOnly
            ? AppSizes.rowPosterWidth(context) * 1.25
            : AppSizes.posterWidth(context);
        final crossAxisCount = landscapeOnly
            ? ((availableWidth + spacing) / (targetWidth + spacing))
                  .floor()
                  .clamp(2, 999)
            : width < 600
            ? 3
            : ((availableWidth + spacing) / (targetWidth + spacing))
                  .floor()
                  .clamp(1, 999);

        return Padding(
          padding: EdgeInsetsDirectional.only(
            start: effectivePadding,
            end: effectivePadding,
          ),
          child: GridView.builder(
            padding: EdgeInsets.zero,
            shrinkWrap: shrinkWrap,
            physics: physics,
            itemCount: items.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: spacing,
              mainAxisSpacing: spacing,
              childAspectRatio: landscapeOnly
                  ? PosterCard.landscapeAspectRatio
                  : AppSizes.posterAspectRatio,
            ),
            itemBuilder: (context, index) {
              final item = items[index];
              final card = PosterCard(
                imageUrl: item.imageUrl,
                title: item.title,
                subtitle: item.subtitle,
                resumePercentage: item.resumePercentage,
                overlayButton: item.overlayButton,
                onTap: item.onTap,
                landscapeArtwork: item.landscapeArtwork,
              );
              if (!item.landscapeArtwork || landscapeOnly) return card;
              // Preserve FaselPlus tracks in mixed feeds while giving Shooflive
              // a genuinely horizontal painted and tappable card.
              return LayoutBuilder(
                builder: (context, slot) => Align(
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    width: slot.maxWidth,
                    height: slot.maxWidth / PosterCard.landscapeAspectRatio,
                    child: card,
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

/// Data model representing an item in the PosterGridSection.
class PosterGridItem {
  final String imageUrl;
  final String title;
  final String? subtitle;
  final double? resumePercentage;
  final Widget? overlayButton;
  final VoidCallback? onTap;
  final bool landscapeArtwork;

  const PosterGridItem({
    required this.imageUrl,
    required this.title,
    this.subtitle,
    this.resumePercentage,
    this.overlayButton,
    this.onTap,
    this.landscapeArtwork = false,
  });
}

/// ---------------------------------------------------------------------------
/// 3. SECTION HEADER WIDGET
/// ---------------------------------------------------------------------------
/// A text label widget above posters.
/// - Text is right-aligned.
/// - Right-padding (left in RTL) is 130.0 on tablet/desktop, and 70.0 on mobile.
class SectionHeader extends StatelessWidget {
  final String title;

  const SectionHeader({super.key, required this.title});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = MediaQuery.sizeOf(context).width;
        final isMobile = width < 600;
        final double paddingEnd;
        final double barHeight;
        final double fontSize;
        final double paddingTop;
        final double paddingBottom;

        if (width >= 1920) {
          paddingEnd = 200.0;
          barHeight = 24.0;
          fontSize = 24.0;
          paddingTop = 36.0;
          paddingBottom = 18.0;
        } else if (width >= 1440) {
          paddingEnd = 160.0;
          barHeight = 20.0;
          fontSize = 21.0;
          paddingTop = 30.0;
          paddingBottom = 16.0;
        } else if (width >= 1024) {
          paddingEnd = 130.0;
          barHeight = 17.0;
          fontSize = 18.0;
          paddingTop = 24.0;
          paddingBottom = 12.0;
        } else if (isMobile) {
          paddingEnd = 70.0;
          barHeight = 12.0;
          fontSize = 14.5;
          paddingTop = 20.0;
          paddingBottom = 10.0;
        } else {
          paddingEnd = 130.0;
          barHeight = 17.0;
          fontSize = 18.0;
          paddingTop = 24.0;
          paddingBottom = 12.0;
        }

        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: AlignmentDirectional.centerStart,
              end: AlignmentDirectional.centerEnd,
              colors: [
                Colors.black.withValues(alpha: 0.85),
                Colors.black.withValues(alpha: 0.0),
              ],
            ),
          ),
          padding: EdgeInsetsDirectional.only(
            start: 20.0,
            end: paddingEnd,
            top: paddingTop,
            bottom: paddingBottom,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 1.5,
                height: barHeight,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(1.0),
                ),
              ),
              const SizedBox(width: 8.0),
              Expanded(
                child: Text(
                  title,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: fontSize,
                    fontWeight: FontWeight.bold,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// ---------------------------------------------------------------------------
/// 4. RESPONSIVE HERO BACKDROP WIDGET
/// ---------------------------------------------------------------------------
/// A premium responsive hero backdrop banner for detail pages.
/// - Backdrop image uses BoxFit.cover.
/// - LayoutBuilder dynamically sets aspect ratios and positioning:
///   - Width < 600 (Phone): aspect ratio 1.1 : 1. Synopsis and metadata are hidden.
///   - Width 600 - 960 (Tablet Portrait): aspect ratio 1.54 : 1. Synopsis width = 488.9px, left offset = 10% of width.
///   - Width 961 - 1200 (Tablet Landscape): aspect ratio 1.82 : 1. Synopsis width = 509.4px, left offset = 30% of width.
/// - Synopsis text is right-aligned but positioned on the start/left section of the banner.
class HeroBackdrop extends StatelessWidget {
  final String imageUrl;
  final String title;
  final String synopsis;
  final List<String> metadata;
  final VoidCallback? onPlayPressed;
  final Widget? watchlistButton;
  final Widget? poster;

  const HeroBackdrop({
    super.key,
    required this.imageUrl,
    required this.title,
    required this.synopsis,
    required this.metadata,
    this.onPlayPressed,
    this.watchlistButton,
    this.poster,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;

        final double aspectRatio;
        final bool showDetails;
        final double synopsisWidth;
        final double startOffset;

        // Dynamic layouts and constraints based on viewport width breakpoints
        if (width < 600) {
          aspectRatio = 1.1; // 1.1 : 1 aspect ratio on phone
          showDetails = false;
          synopsisWidth = 0.0;
          startOffset = 0.0;
        } else if (width < 1024) {
          aspectRatio = 1.54; // 1.54 : 1 aspect ratio on tablet portrait
          showDetails = true;
          synopsisWidth = 488.9;
          startOffset = width * 0.10; // Left offset = 10% of width
        } else if (width < 1440) {
          aspectRatio =
              1.82; // 1.82 : 1 aspect ratio on tablet landscape / desktop
          showDetails = true;
          synopsisWidth = 509.4;
          startOffset = width * 0.30; // Left offset = 30% of width
        } else if (width < 1920) {
          aspectRatio = 1.92; // Wider layout for large monitors
          showDetails = true;
          synopsisWidth = (width * 0.40).clamp(600.0, 800.0);
          startOffset = width * 0.28;
        } else {
          aspectRatio = 2.10; // Ultra-wide layout
          showDetails = true;
          synopsisWidth = (width * 0.38).clamp(700.0, 900.0);
          startOffset = width * 0.26;
        }

        // Clamp the dynamic background height on tablet/desktop to stay within bounds
        final double height = (width / aspectRatio).clamp(
          240.0,
          width < 600 ? 360.0 : 480.0,
        );

        return Container(
          width: width,
          height: height,
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Backdrop Image (BoxFit.cover)
              AppCachedImage(imageUrl: imageUrl, fit: BoxFit.cover),

              // Ambient blend overlays for premium text legibility
              // Overlay 1: Bottom fade matching global dark mode backdrop
              Positioned.directional(
                textDirection: Directionality.of(context),
                start: 0.0,
                end: 0.0,
                bottom: 0.0,
                child: Container(
                  height: height * 0.45,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: AlignmentDirectional.topCenter,
                      end: AlignmentDirectional.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black54,
                        Colors.black,
                      ],
                    ),
                  ),
                ),
              ),

              // Overlay 2: Side shadow focused on content area for better text contrast
              Positioned.directional(
                textDirection: Directionality.of(context),
                start: 0.0,
                top: 0.0,
                bottom: 0.0,
                child: Container(
                  width: showDetails
                      ? (startOffset + synopsisWidth + 80.0).clamp(0.0, width)
                      : width,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: AlignmentDirectional.centerStart,
                      end: AlignmentDirectional.centerEnd,
                      colors: [
                        Colors.black.withValues(alpha: 0.85),
                        Colors.black.withValues(alpha: 0.5),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),

              // Details Overlay Block (Tablet / Desktop Views)
              if (showDetails)
                Positioned.directional(
                  textDirection: Directionality.of(context),
                  start: startOffset, // Mandated dynamic offset
                  top: height * 0.12,
                  bottom: height * 0.08,
                  width: synopsisWidth, // Mandated exact synopsis width
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Mini Poster (on the right in RTL, left in LTR)
                      if (poster != null) ...[
                        poster!,
                        SizedBox(width: context.dp(24.0).clamp(16.0, 32.0)),
                      ],
                      // Text column (on the left in RTL, right in LTR)
                      Expanded(
                        child: Column(
                          crossAxisAlignment:
                              CrossAxisAlignment.start, // Align to right in RTL
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            // Title Text
                            Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.start,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: context.sp(32.0).clamp(24.0, 36.0),
                                fontWeight: FontWeight.bold,
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: 12.0),

                            // Metadata Row
                            if (metadata.isNotEmpty)
                              Directionality(
                                textDirection: TextDirection
                                    .rtl, // Forces metadata item ordering RTL
                                child: Wrap(
                                  spacing: 8.0,
                                  runSpacing: 4.0,
                                  alignment: WrapAlignment.start,
                                  children: metadata.map((meta) {
                                    return Container(
                                      padding: const EdgeInsetsDirectional.only(
                                        start: 10.0,
                                        end: 10.0,
                                        top: 4.0,
                                        bottom: 4.0,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white10,
                                        borderRadius: BorderRadius.circular(
                                          4.0,
                                        ),
                                        border: Border.all(
                                          color: Colors.white12,
                                        ),
                                      ),
                                      child: Text(
                                        meta,
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: context
                                              .sp(12.0)
                                              .clamp(10.0, 14.0),
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                            const SizedBox(height: 16.0),

                            // Touch-optimized actions
                            if (onPlayPressed != null ||
                                watchlistButton != null) ...[
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (onPlayPressed != null)
                                    GestureDetector(
                                      onTap: onPlayPressed,
                                      child: Container(
                                        padding:
                                            EdgeInsetsDirectional.symmetric(
                                              horizontal: context
                                                  .dp(24.0)
                                                  .clamp(16.0, 32.0),
                                              vertical: context
                                                  .dp(10.0)
                                                  .clamp(8.0, 14.0),
                                            ),
                                        decoration: BoxDecoration(
                                          color:
                                              AppColors.primary, // Brand accent
                                          borderRadius: BorderRadius.circular(
                                            4.0,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.play_arrow,
                                              color: Colors.black,
                                              size: context
                                                  .dp(20.0)
                                                  .clamp(18.0, 24.0),
                                            ),
                                            const SizedBox(width: 8.0),
                                            Text(
                                              'تشغيل',
                                              style: TextStyle(
                                                color: Colors.black,
                                                fontWeight: FontWeight.bold,
                                                fontSize: context
                                                    .sp(16.0)
                                                    .clamp(14.0, 18.0),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  if (watchlistButton != null &&
                                      onPlayPressed != null)
                                    SizedBox(
                                      width: context.dp(12.0).clamp(8.0, 16.0),
                                    ),
                                  watchlistButton ?? const SizedBox.shrink(),
                                ],
                              ),
                              const SizedBox(height: 16.0),
                            ],

                            // Synopsis Paragraph
                            Expanded(
                              child: SingleChildScrollView(
                                physics: const BouncingScrollPhysics(),
                                child: Text(
                                  synopsis,
                                  textAlign: TextAlign.start,
                                  style: TextStyle(
                                    color: Colors.white70,
                                    fontSize: context
                                        .sp(14.0)
                                        .clamp(12.0, 16.0),
                                    height: 1.6,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

              // Title Only overlay for phone view (< 600 width)
              if (!showDetails)
                Positioned.directional(
                  textDirection: Directionality.of(context),
                  start: 16.0,
                  end: 16.0,
                  bottom: 20.0,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 24.0,
                          fontWeight: FontWeight.bold,
                          shadows: [
                            Shadow(
                              blurRadius: 10.0,
                              color: Colors.black,
                              offset: Offset(0.0, 2.0),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10.0),
                      if (onPlayPressed != null)
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: GestureDetector(
                            onTap: onPlayPressed,
                            child: Container(
                              padding: const EdgeInsetsDirectional.only(
                                start: 20.0,
                                end: 20.0,
                                top: 8.0,
                                bottom: 8.0,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.primary,
                                borderRadius: BorderRadius.circular(4.0),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.play_arrow,
                                    color: Colors.black,
                                    size: 20,
                                  ),
                                  SizedBox(width: 6.0),
                                  Text(
                                    'تشغيل',
                                    style: TextStyle(
                                      color: Colors.black,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14.0,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
