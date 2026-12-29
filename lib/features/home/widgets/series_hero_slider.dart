import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/features/details/details_page.dart';
import 'package:fasel_plus/features/player/video_player_page.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/premium_watch_button.dart';
import 'package:url_launcher/url_launcher.dart';

double heroHeightForViewport(Size size) {
  if (size.width < 600) return size.height * 0.72;
  final tabletRatio = size.width > size.height ? 0.68 : 0.56;
  return (size.height * tabletRatio).clamp(380.0, 680.0);
}

class SeriesHeroSlider extends StatefulWidget {
  final List<FeaturedContent> featuredContent;
  final FaselService service;
  final UserProfile? profile;

  const SeriesHeroSlider({
    super.key,
    required this.featuredContent,
    required this.service,
    this.profile,
  });

  @override
  State<SeriesHeroSlider> createState() => _SeriesHeroSliderState();
}

class _SeriesHeroSliderState extends State<SeriesHeroSlider> {
  late PageController _heroPageController;
  late Timer _autoScrollTimer;
  static const int _initialPage = 1000;
  int _currentHeroIndex = 0;
  @override
  void initState() {
    super.initState();
    _heroPageController = PageController(initialPage: _initialPage);
    _startAutoScroll();
  }

  void _startAutoScroll() {
    _autoScrollTimer = Timer.periodic(const Duration(seconds: 6), (timer) {
      if (_heroPageController.hasClients) {
        _heroPageController.nextPage(
          duration: const Duration(milliseconds: 800),
          curve: Curves.easeInOut,
        );
      }
    });
  }

  void _stopAutoScroll() {
    _autoScrollTimer.cancel();
  }

  void _restartAutoScroll() {
    _stopAutoScroll();
    _startAutoScroll();
  }

  @override
  void dispose() {
    _stopAutoScroll();
    _heroPageController.dispose();
    super.dispose();
  }

  void _openWatchLink(BuildContext context, FeaturedContent content) {
    if (content.source == ContentSource.shooflive &&
        content.contentType == 'movies') {
      unawaited(_openShoofliveMovie(content));
      return;
    }
    final url = content.watchUrl!;
    if (url.contains('/watch/') && url.contains('playback=')) {
      final normalizedUrl = url.startsWith('http')
          ? url
          : '${BaseService.baseUrl}$url';
      Navigator.push(
        context,
        CupertinoPageRoute(
          builder: (_) => VideoPlayerPage(
            service: widget.service,
            watchUrl: normalizedUrl,
            title: content.title,
            subtitle: content.watchSubtext,
            posterUrl: content.backdropUrl,
            dataType: content.contentType,
            fallbackMovie: Movie(
              title: content.title,
              imageUrl: content.backdropUrl,
              contentUrl: content.contentUrl,
              dataEpisode: content.watchSubtext,
              dataType: content.contentType,
              source: content.source ?? ContentSource.faselPlus,
            ),
          ),
        ),
      );
    } else {
      final movie = Movie(
        title: content.title,
        imageUrl: content.backdropUrl,
        contentUrl: content.contentUrl,
        source: content.source ?? ContentSource.faselPlus,
      );
      Navigator.push(
        context,
        ContentDetailsPage.prefetchRoute(
          service: widget.service,
          movie: movie,
          profile: widget.profile,
        ),
      );
    }
  }

  Future<void> _openShoofliveMovie(FeaturedContent content) async {
    final uri = Uri.tryParse(content.contentUrl);
    if (uri == null ||
        !ShoofliveService.isShoofliveUrl(uri) ||
        !uri.path.contains('/movies/')) {
      return;
    }

    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Report the failed external handoff below.
    }
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('تعذّر فتح صفحة الفيلم.')));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.featuredContent.isEmpty) return const SizedBox.shrink();

    final size = MediaQuery.sizeOf(context);
    final topPadding = MediaQuery.paddingOf(context).top;

    // Keep the cinematic phone hero while freeing vertical space on tablets.
    final heroHeight = heroHeightForViewport(size);

    return SizedBox(
      height: heroHeight,
      child: Stack(
        children: [
          // ── Swipeable Page View (touch-only, no arrows) ──
          PageView.builder(
            controller: _heroPageController,
            onPageChanged: (index) {
              setState(() {
                _currentHeroIndex = index % widget.featuredContent.length;
              });
              _restartAutoScroll();
            },
            itemBuilder: (context, index) {
              final realIndex = index % widget.featuredContent.length;
              return _buildHeroItem(
                widget.featuredContent[realIndex],
                heroHeight,
                topPadding,
              );
            },
          ),

          // ── Page Dots Indicator ──
          if (widget.featuredContent.length > 1)
            Positioned(
              bottom: 20,
              left: 0,
              right: 0,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(
                  widget.featuredContent.length,
                  (index) => AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: _currentHeroIndex == index ? 22 : 7,
                    height: 4,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      color: _currentHeroIndex == index
                          ? Colors.white
                          : Colors.white38,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHeroItem(
    FeaturedContent content,
    double heroHeight,
    double topPadding,
  ) {
    final isShooflive = content.source == ContentSource.shooflive;
    final isCompactShooflive =
        isShooflive && MediaQuery.sizeOf(context).width < 768;
    final backdropUrl =
        isCompactShooflive && content.mobileBackdropUrl?.isNotEmpty == true
        ? content.mobileBackdropUrl!
        : content.backdropUrl;

    return GestureDetector(
      onTap: () {
        if (isShooflive && content.contentType == 'movies') {
          unawaited(_openShoofliveMovie(content));
          return;
        }
        final movie = Movie(
          title: content.title,
          imageUrl: content.backdropUrl,
          contentUrl: content.contentUrl,
          source: content.source ?? ContentSource.faselPlus,
        );
        Navigator.push(
          context,
          ContentDetailsPage.prefetchRoute(
            service: widget.service,
            movie: movie,
            profile: widget.profile,
          ),
        );
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          // ── Full-bleed Background Image ──
          AppCachedImage(
            imageUrl: backdropUrl,
            fit: BoxFit.cover,
            alignment: isShooflive ? Alignment.center : Alignment.topCenter,
          ),

          // ── Dark gradient overlay (bottom-heavy) ──
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.10),
                    Colors.black.withValues(alpha: 0.15),
                    Colors.black.withValues(alpha: 0.50),
                    Colors.black.withValues(alpha: 0.88),
                    Colors.black,
                  ],
                  stops: const [0.0, 0.25, 0.55, 0.78, 1.0],
                ),
              ),
            ),
          ),

          // ── Content (bottom-aligned) ──
          Positioned(
            left: 20,
            right: 20,
            bottom: 36,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Category badge
                if (content.category != null) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 3,
                        height: 10,
                        decoration: BoxDecoration(
                          color: AppColors.primary,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        content.category!,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],

                // Keep the published Arabic wordmark when the source provides one.
                if (content.logoUrl?.isNotEmpty == true)
                  Semantics(
                    label: content.title,
                    image: true,
                    child: AppCachedImage(
                      imageUrl: content.logoUrl!,
                      fit: BoxFit.contain,
                      width: 220,
                      height: 82,
                      errorWidget: Text(
                        content.title,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  )
                else
                  Text(
                    content.title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                      height: 1.1,
                      shadows: [
                        Shadow(
                          color: Colors.black,
                          blurRadius: 20,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                  ),
                if (content.tagline?.isNotEmpty == true) ...[
                  const SizedBox(height: 8),
                  Text(
                    content.tagline!,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isShooflive ? AppColors.primary : Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      height: 1.35,
                    ),
                  ),
                ],

                // Shooflive hides detailed metadata and synopsis on compact screens.
                if (!isCompactShooflive || isShooflive) ...[
                  const SizedBox(height: 8),
                  _buildMetaRow(content),
                ],
                const SizedBox(height: 14),

                // Watch Now button
                if (content.watchUrl != null) _buildPlayButton(content),

                if (content.description.isNotEmpty && !isCompactShooflive) ...[
                  const SizedBox(height: 12),
                  Text(
                    content.description,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 12,
                      height: 1.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetaRow(FeaturedContent content) {
    final isShooflive = content.source == ContentSource.shooflive;
    final parts = <String>[];
    if (content.contentType != null && content.contentType!.isNotEmpty) {
      parts.add(
        isShooflive
            ? (content.contentType == 'tv' ? 'مسلسل' : 'فيلم')
            : (content.contentType == 'tv' ? 'TV Show' : 'Movie'),
      );
    }
    if (content.ageRating?.isNotEmpty == true) parts.add(content.ageRating!);
    if (content.year?.isNotEmpty == true) parts.add(content.year!);
    if (isShooflive) {
      parts
        ..addAll(content.countries)
        ..addAll(content.genres);
    }

    final children = <Widget>[
      if (content.rating?.isNotEmpty == true)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          decoration: BoxDecoration(
            color: const Color(0xFFF5C518),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Text(
            'IMDb ${content.rating}',
            style: const TextStyle(
              color: Colors.black,
              fontWeight: FontWeight.bold,
              fontSize: 9,
            ),
          ),
        ),
      if (parts.isNotEmpty)
        Text(
          parts.join(' • '),
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white60,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
        ),
    ];
    if (children.isEmpty) return const SizedBox.shrink();
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: children,
    );
  }

  Widget _buildPlayButton(FeaturedContent content) {
    return PremiumWatchButton(
      contentUrl: content.contentUrl,
      service: widget.service,
      profile: widget.profile,
      onPlayTap: () => _openWatchLink(context, content),
      title: content.watchButtonLabel ?? 'مشاهدة الآن',
      subtitle: content.watchSubtext,
      contentType: content.contentType,
      section: content.section,
      posterUrl: content.backdropUrl,
    );
  }
}
