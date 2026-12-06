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
import 'package:fasel_plus/core/widgets/my_list_button.dart';

/// صفحة المسلسلات - تعرض قائمة المسلسلات مع بوستر كبير في الأعلى
class SeriesPage extends StatefulWidget {
  final FaselService service;
  final bool embedded;
  final UserProfile? profile;

  const SeriesPage({
    super.key,
    required this.service,
    this.embedded = false,
    this.profile,
  });

  @override
  State<SeriesPage> createState() => _SeriesPageState();
}

class _SeriesPageState extends State<SeriesPage> {
  List<SliderSection> _sections = [];
  final Map<String, List<Movie>> _sectionMovies = {};
  List<FeaturedContent> _featuredContent = [];
  bool _isLoading = true;
  String? _errorMessage;
  double _scrollOffset = 0.0;

  @override
  void initState() {
    super.initState();
    _loadSeriesData();
  }

  Future<void> _loadSeriesData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final results = await Future.wait([
        widget.service.fetchSeriesFeaturedContent(),
        widget.service.fetchSeriesPageData(),
      ]);

      final featured = results[0] as List<FeaturedContent>;
      final sections = results[1] as List<SliderSection>;

      if (!mounted) return;

      // Filter out favorite sections
      final filteredSections = sections
          .where((s) => !s.title.contains('المفضلة'))
          .toList();

      setState(() {
        _featuredContent = featured;
        _sections = filteredSections;
      });

      // All sections are fetched before the loading screen is dismissed, so the
      // page never shows a few rows while the rest are still skeletons.
      await _loadSectionsProgressively(filteredSections);
      if (mounted) setState(() => _isLoading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'حدث خطأ أثناء تحميل المسلسلات: $e';
        });
      }
    }
  }

  Future<void> _loadSectionsProgressively(List<SliderSection> sections) async {
    const maxConcurrency = 5;
    final fetched = <String, List<Movie>>{};

    // Sections that arrive with their first page of rows.
    for (final section in sections) {
      if (section.initialMovies.isNotEmpty) {
        fetched[section.requestKey] = section.initialMovies;
      }
    }

    final needsFetch = sections.where((s) => s.initialMovies.isEmpty).toList();
    for (var i = 0; i < needsFetch.length; i += maxConcurrency) {
      final chunk = needsFetch.skip(i).take(maxConcurrency);
      final results = await Future.wait(
        chunk.map((section) async {
          try {
            final movies = await widget.service.fetchSeriesSectionContent(
              section.requestKey,
            );
            return MapEntry(section.requestKey, movies);
          } catch (_) {
            return MapEntry(section.requestKey, <Movie>[]);
          }
        }),
      );
      fetched.addEntries(results);
    }

    if (!mounted) return;
    setState(() => _sectionMovies.addAll(fetched));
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

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(CupertinoIcons.tv, size: 48, color: Colors.white38),
            const SizedBox(height: 16),
            const Text(
              'لا يوجد مسلسلات حالياً',
              style: TextStyle(color: Colors.white60),
            ),
            const SizedBox(height: 24),
            CupertinoButton(
              color: const Color(0xFF2C2C2E),
              onPressed: _loadSeriesData,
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
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppLoader(),
            SizedBox(height: 16),
            Text(
              'جاري تحميل المسلسلات...',
              style: TextStyle(color: CupertinoColors.systemGrey, fontSize: 15),
            ),
          ],
        ),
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
                onPressed: _loadSeriesData,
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
          widget.service.invalidateCataloguePage('series');
          return _loadSeriesData();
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
        title: const Text('المسلسلات'),
        centerTitle: true,
        actions: [
          MyListButton(service: widget.service, profile: widget.profile),
        ],
      ),
      body: content,
    );
  }
}

