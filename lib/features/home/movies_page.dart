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

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  // ... (loadData logic remains the same, assuming it's correct) ...
  Future<void> _loadData() async {
    setState(() => _isLoading = true);

    try {
      final results = await Future.wait([
        widget.service.fetchMoviesFeaturedContent(),
        widget.service.fetchMoviesPageData(),
      ]);

      if (mounted) {
        final allSections = results[1] as List<SliderSection>;
        // Filter out favorite sections
        final filteredSections = allSections
            .where((s) => !s.title.contains('المفضلة'))
            .toList();

        setState(() {
          _featuredContent = results[0] as List<FeaturedContent>;
          _sections = filteredSections;
          _isLoading = false;
        });

        // Progressive loading: max 3 concurrent section fetches, single setState at end
        await _loadSectionsProgressively(_sections);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _loadSectionsProgressively(List<SliderSection> sections) async {
    const maxConcurrency = 3;
    final Map<String, List<Movie>> batch = {};

    // Separate sections with initial data from those needing fetch
    for (var section in sections) {
      if (section.initialMovies.isNotEmpty) {
        batch[section.requestKey] = section.initialMovies;
      }
    }

    // Apply initial data immediately if any
    if (batch.isNotEmpty && mounted) {
      setState(() => _sectionMovies.addAll(batch));
      batch.clear();
    }

    // Load remaining sections with concurrency limit
    final needsFetch = sections.where((s) => s.initialMovies.isEmpty).toList();
    for (var i = 0; i < needsFetch.length; i += maxConcurrency) {
      final chunk = needsFetch.skip(i).take(maxConcurrency);
      final results = await Future.wait(
        chunk.map((section) async {
          try {
            final movies = await widget.service.fetchMoviesSectionContent(
              section.requestKey,
            );
            return MapEntry(section.requestKey, movies);
          } catch (_) {
            return MapEntry(section.requestKey, <Movie>[]);
          }
        }),
      );

      if (!mounted) return;
      setState(() {
        for (var entry in results) {
          _sectionMovies[entry.key] = entry.value;
        }
      });
    }
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(CupertinoIcons.film, size: 48, color: Colors.white38),
          const SizedBox(height: 16),
          const Text(
            'لا يوجد محتوى للأفلام حالياً',
            style: TextStyle(color: Colors.white60),
          ),
          const SizedBox(height: 24),
          ElevatedButton(
            onPressed: _loadData,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: Colors.black,
            ),
            child: const Text('إعادة المحاولة'),
          ),
        ],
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

    if (_featuredContent.isEmpty && _sections.isEmpty) {
      return _buildEmptyState();
    }

    final content = RefreshIndicator(
      onRefresh: _loadData,
      color: Colors.white,
      backgroundColor: Colors.black54,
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
        title: const Text('الأفلام'),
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
                  horizontal: context.dp(context.isPhone ? 4.0 : 6.0),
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

