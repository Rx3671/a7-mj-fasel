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
import 'package:fasel_plus/core/widgets/my_list_button.dart';

import 'package:fasel_plus/core/widgets/responsive_widgets.dart';

class MoviesPage extends StatefulWidget {
  final FaselService service;
  final bool embedded;
  final UserProfile? profile;

  const MoviesPage({
    super.key,
    required this.service,
    this.embedded = false,
    this.profile,
  });

  @override
  State<MoviesPage> createState() => _MoviesPageState();
}

class _MoviesPageState extends State<MoviesPage> {
  // ... (state variables remain the same) ...
  bool _isLoading = true;
  List<FeaturedContent> _featuredContent = [];
  List<SliderSection> _sections = [];
  final Map<String, List<Movie>> _sectionMovies = {};
  double _scrollOffset = 0.0;
  int _loadId = 0;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  // ... (loadData logic remains the same, assuming it's correct) ...
  Future<void> _loadData() async {
    final loadId = ++_loadId;
    setState(() {
      _isLoading = true;
      _sectionMovies.clear();
    });

    try {
      final results = await Future.wait([
        widget.service.fetchMoviesFeaturedContent(),
        widget.service.fetchMoviesPageData(),
      ]);
      if (!mounted || loadId != _loadId) return;
      final allSections = results[1] as List<SliderSection>;
      final filteredSections = allSections
          .where((s) => !s.title.contains('المفضلة'))
          .toList();
      setState(() {
        _featuredContent = results[0] as List<FeaturedContent>;
        _sections = filteredSections;
        // The hero and section metadata are ready; do not wait for every row.
        _isLoading = false;
      });
      await _loadSectionsProgressively(filteredSections, loadId);
    } catch (e) {
      if (mounted && loadId == _loadId) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _loadSectionsProgressively(
    List<SliderSection> sections,
    int loadId,
  ) async {
    final initial = <String, List<Movie>>{
      for (final section in sections)
        if (section.initialMovies.isNotEmpty)
          section.requestKey: section.initialMovies,
    };
    if (initial.isNotEmpty && mounted && loadId == _loadId) {
      setState(() => _sectionMovies.addAll(initial));
    }

    final needsFetch = sections.where((s) => s.initialMovies.isEmpty).toList();
    var index = 0;
    while (index < needsFetch.length) {
      if (!mounted || loadId != _loadId) return;
      final chunk = needsFetch.skip(index).take(index == 0 ? 2 : 5).toList();
      index += chunk.length;
      await Future.wait(
        chunk.map((section) async {
          List<Movie> movies;
          try {
            movies = await widget.service.fetchMoviesSectionContent(
              section.requestKey,
            );
          } catch (_) {
            movies = <Movie>[];
          }
          if (mounted && loadId == _loadId) {
            setState(() => _sectionMovies[section.requestKey] = movies);
          }
        }),
      );
    }
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(CupertinoIcons.film, size: 44, color: Colors.white38),
          const SizedBox(height: 16),
          const Text(
            'لا يوجد محتوى للأفلام حالياً',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontFamily: 'ThmanyahSans',
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 22),
          CupertinoButton(
            color: AppColors.surfaceElevated,
            onPressed: _loadData,
            child: const Text(
              'إعادة المحاولة',
              style: TextStyle(color: Colors.white, fontFamily: 'ThmanyahSans'),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        backgroundColor: AppColors.background,
        body: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppLoader(),
              SizedBox(height: 16),
              Text(
                'جارٍ تحميل الأفلام…',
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

    if (_featuredContent.isEmpty && _sections.isEmpty) {
      return _buildEmptyState();
    }

    final content = RefreshIndicator(
      onRefresh: () {
        widget.service.invalidateCataloguePage('movies');
        return _loadData();
      },
      color: Colors.white,
      backgroundColor: AppColors.surface,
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
        child: ListView(
          padding: EdgeInsets.only(
            top: _featuredContent.isEmpty
                ? (MediaQuery.of(context).padding.top +
                      context.dp(context.isPhone ? 48.0 : 64.0))
                : 0.0,
            bottom: 80,
          ),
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
    );

    if (widget.embedded) {
      return ColoredBox(color: AppColors.background, child: content);
    }

    final bool isAtTop = _scrollOffset <= 0;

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
          'الأفلام',
          style: TextStyle(
            color: Colors.white,
            fontFamily: 'ThmanyahSans',
            fontWeight: FontWeight.w700,
          ),
        ),
        centerTitle: true,
        actions: [
          MyListButton(service: widget.service, profile: widget.profile),
        ],
      ),
      body: content,
    );
  }

  Widget _buildSection(SliderSection section) {
    final movies = _sectionMovies[section.requestKey] ?? [];

    if (movies.isEmpty && section.initialMovies.isEmpty) {
      return const SizedBox.shrink();
    }

    final displayList = movies.isNotEmpty ? movies : section.initialMovies;
    if (displayList.isEmpty) return const SizedBox.shrink();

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
            itemCount: displayList.length,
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
                  movie: displayList[index],
                  service: widget.service,
                  profile: widget.profile,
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
}
