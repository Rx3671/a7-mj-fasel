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
      final needsFetch = sections
          .where((s) => s.initialMovies.isEmpty)
          .toList();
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
              size: 44,
              color: Colors.white38,
            ),
            const SizedBox(height: 16),
            const Text(
              'لا يوجد أنمي حالياً',
              style: TextStyle(
                color: AppColors.textSecondary,
                fontFamily: 'ThmanyahSans',
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 22),
            CupertinoButton(
              color: AppColors.surfaceElevated,
              onPressed: _loadAnimeData,
              child: const Text(
                'إعادة المحاولة',
                style: TextStyle(
                  color: Colors.white,
                  fontFamily: 'ThmanyahSans',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return _buildPageFrame(
        body: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppLoader(),
              SizedBox(height: 16),
              Text(
                'جارٍ تحميل الأنمي…',
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontFamily: 'ThmanyahSans',
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_errorMessage != null) {
      return _buildPageFrame(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  CupertinoIcons.exclamationmark_triangle,
                  color: AppColors.accent,
                  size: 48,
                ),
                const SizedBox(height: 16),
                Text(
                  _errorMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontFamily: 'ThmanyahSans',
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 24),
                CupertinoButton(
                  color: AppColors.surfaceElevated,
                  onPressed: _loadAnimeData,
                  child: const Text(
                    'إعادة المحاولة',
                    style: TextStyle(
                      color: Colors.white,
                      fontFamily: 'ThmanyahSans',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_sections.isEmpty && _featuredContent.isEmpty) {
      return _buildPageFrame(body: _buildEmptyState());
    }

    final content = RefreshIndicator(
      color: Colors.white,
      backgroundColor: AppColors.surface,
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

    return _buildPageFrame(body: content);
  }

  Widget _buildPageFrame({required Widget body}) {
    if (widget.embedded) {
      return ColoredBox(color: AppColors.background, child: body);
    }

    final isAtTop = _scrollOffset <= 0;
    return Scaffold(
      backgroundColor: AppColors.background,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        automaticallyImplyLeading: false,
        flexibleSpace: ClipRRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeInOut,
              decoration: BoxDecoration(
                color: AppColors.background.withValues(
                  alpha: isAtTop ? 0.32 : 0.90,
                ),
                border: Border(
                  bottom: BorderSide(
                    color: Colors.white.withValues(
                      alpha: isAtTop ? 0.03 : 0.08,
                    ),
                    width: 0.5,
                  ),
                ),
              ),
            ),
          ),
        ),
        elevation: 0,
        leading: const AppBackButton(),
        title: const Text(
          'الأنمي',
          style: TextStyle(
            color: Colors.white,
            fontFamily: 'ThmanyahSans',
            fontWeight: FontWeight.w700,
          ),
        ),
        centerTitle: true,
      ),
      body: body,
    );
  }
}
