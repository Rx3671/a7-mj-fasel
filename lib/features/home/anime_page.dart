import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/utils/scroll_state.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/features/home/widgets/series_hero_slider.dart';
import 'package:fasel_plus/core/widgets/shared_movie_card.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';
import 'package:fasel_plus/core/widgets/responsive_widgets.dart';

/// صفحة الأنمي - تعرض قائمة الأنمي مع بوستر كبير في الأعلى
/// Anime Page - Displays a list of Anime with a large hero poster at the top
class AnimePage extends StatefulWidget {
  final FaselService service;
  final bool embedded;
  final UserProfile? profile;

  const AnimePage({
    super.key,
    required this.service,
    this.embedded = false,
    this.profile,
  });

  @override
  State<AnimePage> createState() => _AnimePageState();
}

class _AnimePageState extends State<AnimePage> {
  List<SliderSection> _sections = [];
  Map<String, List<Movie>> _sectionMovies = {};
  List<FeaturedContent> _featuredContent = [];
  bool _isLoading = true;
  String? _errorMessage;
  double _scrollOffset = 0.0;

  @override
  void initState() {
    super.initState();
    _loadAnimeData();
  }

  Future<void> _loadAnimeData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final results = await Future.wait([
        widget.service.fetchAnimeFeaturedContent(),
        widget.service.fetchAnimePageData(),
      ]);

      final featured = results[0] as List<FeaturedContent>;
      final sections = results[1] as List<SliderSection>;

      // Bounded concurrency, one publish: every section appears together.
      const maxConcurrency = 5;
      final moviesMap = <String, List<Movie>>{};
      for (final section in sections) {
        if (section.initialMovies.isNotEmpty) {
          moviesMap[section.requestKey] = section.initialMovies;
        }
      }
      final needsFetch = sections.where((s) => s.initialMovies.isEmpty).toList();
      for (var i = 0; i < needsFetch.length; i += maxConcurrency) {
        final chunk = needsFetch.skip(i).take(maxConcurrency);
        final batch = await Future.wait(
          chunk.map((section) async {
            try {
              final movies = await widget.service.fetchAnimeSectionContent(
                section.requestKey,
              );
              return MapEntry(section.requestKey, movies);
            } catch (_) {
              return MapEntry(section.requestKey, <Movie>[]);
            }
          }),
        );
        moviesMap.addEntries(batch);
      }

      if (!mounted) return;

      setState(() {
        _featuredContent = featured;
        _sections = sections;
        _sectionMovies = moviesMap;
        _isLoading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'حدث خطأ أثناء تحميل صفحة الأنمي';
        });
      }
    }
  }

  Widget _buildSection(SliderSection section) {
    final movies = _sectionMovies[section.requestKey] ?? [];
    if (movies.isEmpty) return const SizedBox.shrink();

    final isContinueWatching =
        section.title.contains('متابعة المشاهدة') ||
        section.requestKey.contains('continue');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(title: section.title),
        SizedBox(
          height: AppSizes.posterSectionHeight(
            context,
            isContinueWatching: isContinueWatching,
          ),
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsetsDirectional.only(
              start: context.dp(16.0),
              end: context.dp(8.0),
            ),
            itemCount: movies.length,
            itemBuilder: (context, index) {
              final showTitle =
                  section.title.contains('متابعة المشاهدة') ||
                  section.title.contains('حلقات') ||
                  section.title.contains('الحلقات') ||
                  section.requestKey.contains('episode') ||
                  section.requestKey.contains('continue');
              return Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: context.posterRowSpacing / 2,
                ),
                child: SharedMovieCard(
                  movie: movies[index],
                  service: widget.service,
                  profile: widget.profile ?? widget.service.currentProfile,
                  showTitleOverlay: showTitle,
                  forcePlayer: showTitle,
                  customWidth: isContinueWatching
                      ? AppSizes.continuePosterWidth(context)
                      : AppSizes.rowPosterWidth(context),
                  customHeight: isContinueWatching
                      ? null
                      : AppSizes.rowPosterHeight(context),
                  ratio: isContinueWatching
                      ? AppSizes.posterAspectRatio
                      : AppSizes.rowPosterAspectRatio,
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              CupertinoIcons.sparkles,
              size: 48,
              color: Colors.white38,
            ),
            const SizedBox(height: 16),
            const Text(
              'لا يوجد أنمي حالياً',
              style: TextStyle(color: Colors.white60),
            ),
            const SizedBox(height: 24),
            CupertinoButton(
              color: const Color(0xFF2C2C2E),
              onPressed: _loadAnimeData,
              child: const Text('إعادة المحاولة'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: const Center(child: AppLoader()),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                CupertinoIcons.exclamationmark_triangle,
                color: CupertinoColors.systemRed,
                size: 48,
              ),
              const SizedBox(height: 16),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: CupertinoColors.systemGrey,
                  fontSize: 15,
                ),
              ),
              const SizedBox(height: 24),
              CupertinoButton(
                color: const Color(0xFF2C2C2E),
                onPressed: _loadAnimeData,
                child: const Text('إعادة المحاولة'),
              ),
            ],
          ),
        ),
      );
    }

    if (_sections.isEmpty && _featuredContent.isEmpty) {
      return _buildEmptyState();
    }

    final content = RefreshIndicator(
      color: Colors.white,
      backgroundColor: Colors.black54,
      onRefresh: () {
          widget.service.invalidateCataloguePage('anime');
          return _loadAnimeData();
        },
      child: NotificationListener<ScrollNotification>(
        onNotification: (ScrollNotification notification) {
          if (notification.depth != 0 ||
              notification.metrics.axis != Axis.vertical) {
            return false;
          }
          final pixels = notification.metrics.pixels;
          if (pixels == _scrollOffset) return false;
          runOutsideLayout(() {
            if (!mounted) return;
            setState(() => _scrollOffset = pixels);
          });
          return false;
        },
        child: SingleChildScrollView(
          padding: EdgeInsets.only(
            top: _featuredContent.isEmpty
                ? (MediaQuery.of(context).padding.top +
                    context.dp(context.isPhone ? 48.0 : 64.0))
                : 0.0,
            bottom: 80, // Unified bottom spacing
          ),
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_featuredContent.isNotEmpty) ...[
                SeriesHeroSlider(
                  featuredContent: _featuredContent,
                  service: widget.service,
                  profile: widget.profile ?? widget.service.currentProfile,
                ),
                const SizedBox(height: 2), // Reduced from 16 to match home page
              ],

              if (_sections.isNotEmpty)
                ..._sections.map((section) => _buildSection(section)),
            ],
          ),
        ),
      ),
    );

    if (widget.embedded) {
      return content;
    }

    final bool isAtTop = _scrollOffset <= 0;

    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        automaticallyImplyLeading: false,
        flexibleSpace: ClipRRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 25.0, sigmaY: 25.0),
            child: Stack(
              children: [
                AnimatedOpacity(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeInOut,
                  opacity: isAtTop ? 0.0 : 0.55,
                  child: Container(color: Colors.black),
                ),
                AnimatedOpacity(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeInOut,
                  opacity: isAtTop ? 1.0 : 0.0,
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [
                          const Color(
                            0xFFFF4081,
                          ).withValues(alpha: 0.22), // Soft bright pink (Left)
                          const Color(0xFF00B0FF).withValues(
                            alpha: 0.22,
                          ), // Soft bright blue (Middle)
                          const Color(
                            0xFFFF4081,
                          ).withValues(alpha: 0.22), // Soft bright pink (Right)
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        elevation: 0,
        leading: const AppBackButton(),
        title: const Text('أنمي'),
        centerTitle: true,
      ),
      body: content,
    );
  }
}
