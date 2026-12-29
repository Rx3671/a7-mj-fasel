import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/features/details/details_page.dart';
import 'package:fasel_plus/features/player/video_player_page.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';
import 'package:fasel_plus/core/widgets/responsive_widgets.dart';

class ExplorePage extends StatefulWidget {
  final FaselService service;
  final bool embedded;
  final UserProfile? profile;

  const ExplorePage({
    super.key,
    required this.service,
    this.embedded = false,
    this.profile,
  });

  @override
  State<ExplorePage> createState() => _ExplorePageState();
}

class _ExplorePageState extends State<ExplorePage> {
  // Filter states
  String _selectedType = 'all';
  String _selectedGenre = 'all';
  String _selectedYear = 'all';
  String _selectedCountry = 'all';
  String _selectedAgeRate = 'all';

  // Filter options
  final Map<String, String> _types = {
    'all': 'الجميع',
    'foreign_movies': 'أفلام أجنبية',
    'dubbed_movies': 'أفلام مدبلجة',
    'hindi_movies': 'أفلام هندية',
    'asian_movies': 'أفلام آسيوية',
    'anime_movies': 'أفلام أنمي',
    'series': 'مسلسلات أجنبية',
    'asian_series': 'مسلسلات آسيوية',
    'tvshows': 'برامج تلفزيونية',
    'anime_series': 'مسلسلات أنمي',
  };

  final Map<String, String> _genres = {
    'all': 'الجميع',
    '26946': 'أكشن',
    '26979': 'مغامرات',
    '27155': 'أنيميشن',
    '27156': 'كوميديا',
    '27108': 'جريمة',
    '26947': 'دراما',
    '27134': 'عائلي',
    '27157': 'خيال',
    '27417': 'رعب',
    '27008': 'غموض',
    '27716': 'رومانسي',
    '27673': 'خيال علمي',
    '27109': 'إثارة',
    '38990': 'حرب',
  };

  final Map<String, String> _years = {
    'all': 'الجميع',
    '242085': '2026',
    '228673': '2025',
    '211602': '2024',
    '198152': '2023',
    '26948': '2022',
    '27009': '2021',
    '27099': '2020',
    '27374': '2019',
    '27485': '2018',
    '28428': '2017',
    '28567': '2016',
    '28872': '2015',
  };

  final Map<String, String> _countries = {
    'all': 'الجميع',
    '26950': 'أمريكا',
    '26982': 'بريطانيا',
    '33993': 'فرنسا',
    '31776': 'ألمانيا',
    '29258': 'إيطاليا',
    '27158': 'اليابان',
    '27010': 'كوريا',
    '28455': 'الصين',
    '35947': 'الهند',
    '37892': 'تركيا',
    '99527': 'مصر',
  };

  final Map<String, String> _ageRates = {
    'all': 'الجميع',
    '70680': 'G',
    '39632': 'PG',
    '26949': 'PG-13',
    '64728': 'R',
    '26981': 'TV-MA',
  };

  // Data
  List<Movie> _results = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  int _currentPage = 1;
  bool _hasMore = true;
  int _loadId = 0; // Async token for filtering and pagination

  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _fetchData();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      _fetchData(loadMore: true);
    }
  }

  Future<void> _fetchData({bool loadMore = false}) async {
    // Preserve token for loadMore, increment for new filter/refresh
    final int currentLoadId = loadMore ? _loadId : ++_loadId;

    if (loadMore) {
      if (_isLoadingMore || !_hasMore) return;
      setState(() => _isLoadingMore = true);
    } else {
      setState(() {
        _isLoading = true;
        _results = [];
        _currentPage = 1;
        _hasMore = true;
      });
    }

    try {
      final newItems = await widget.service.fetchExploreContent(
        type: _selectedType,
        genre: _selectedGenre,
        year: _selectedYear,
        country: _selectedCountry,
        ageRate: _selectedAgeRate,
        page: _currentPage,
      );

      if (mounted && currentLoadId == _loadId) {
        setState(() {
          if (newItems.isEmpty) {
            _hasMore = false;
          } else {
            _results.addAll(newItems);
            _currentPage++;
          }
        });
      }
    } catch (e) {
      debugPrint('Explore Error: $e');
    } finally {
      if (mounted && currentLoadId == _loadId) {
        setState(() {
          _isLoading = false;
          _isLoadingMore = false;
        });
      }
    }
  }

  Widget _buildFilterChip(
    String label,
    String value,
    String selected,
    Map<String, String> options,
    Function(String) onChanged,
  ) {
    final isSelected = value != 'all';
    final displayValue = options[value] ?? label;
    return GestureDetector(
      onTap: () => _showFilterSheet(label, options, selected, onChanged),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        margin: const EdgeInsets.only(bottom: 4),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.surfaceElevated : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected
                ? Colors.white.withValues(alpha: 0.55)
                : AppColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$label: $displayValue',
              style: TextStyle(
                color: isSelected ? Colors.white : Colors.white70,
                fontFamily: 'ThmanyahSans',
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            const SizedBox(width: 4),
            Icon(CupertinoIcons.chevron_down, size: 12, color: Colors.white60),
          ],
        ),
      ),
    );
  }

  void _showFilterSheet(
    String title,
    Map<String, String> options,
    String selected,
    Function(String) onChanged,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        final viewInsets = MediaQuery.viewInsetsOf(context);
        final availableHeight =
            MediaQuery.sizeOf(context).height - viewInsets.bottom - 32;
        return Container(
          height: availableHeight.clamp(0.0, 500.0),
          margin: const EdgeInsets.all(16),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16.0, sigmaY: 16.0),
              child: Container(
                decoration: BoxDecoration(
                  color: AppColors.surface.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.border),
                ),
                // The options are ListTiles, which paint their ink on the nearest
                // Material ancestor. The coloured Container above sits between
                // them and the sheet's Material, which Flutter asserts against, so
                // give the list a transparent Material of its own.
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    children: [
                      const SizedBox(height: 12),
                      Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                        decoration: const BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: Colors.white12),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              title,
                              style: const TextStyle(
                                color: Colors.white,
                                fontFamily: 'ThmanyahSans',
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            CupertinoButton(
                              padding: EdgeInsets.zero,
                              onPressed: () => Navigator.pop(context),
                              child: const Text(
                                'إغلاق',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontFamily: 'ThmanyahSans',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView.builder(
                          physics: const BouncingScrollPhysics(),
                          itemCount: options.length,
                          itemBuilder: (context, index) {
                            final key = options.keys.elementAt(index);
                            final value = options[key]!;
                            final isSelected = key == selected;
                            return ListTile(
                              selected: isSelected,
                              selectedTileColor: AppColors.surfaceElevated
                                  .withValues(alpha: 0.5),
                              title: Text(
                                value,
                                style: TextStyle(
                                  color: isSelected
                                      ? Colors.white
                                      : Colors.white70,
                                  fontFamily: 'ThmanyahSans',
                                  fontWeight: isSelected
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                ),
                              ),
                              trailing: isSelected
                                  ? const Icon(
                                      CupertinoIcons.check_mark,
                                      color: Colors.white,
                                    )
                                  : null,
                              onTap: () {
                                onChanged(key);
                                Navigator.pop(context);
                                _fetchData();
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildItemCard(Movie movie) {
    return PosterCard(
      imageUrl: movie.imageUrl,
      title: movie.title,
      onTap: () {
        if (movie.contentUrl.contains('/watch/') &&
            movie.contentUrl.contains('playback=')) {
          Navigator.push(
            context,
            CupertinoPageRoute(
              builder: (_) => VideoPlayerPage(
                service: widget.service,
                watchUrl: movie.contentUrl,
                title: movie.title,
                posterUrl: movie.imageUrl,
                dataType: movie.dataType,
                fallbackMovie: movie,
              ),
            ),
          );
        } else {
          Navigator.push(
            context,
            ContentDetailsPage.prefetchRoute(
              service: widget.service,
              movie: movie,
              profile: widget.profile ?? widget.service.currentProfile,
            ),
          );
        }
      },
    );
  }

  Widget _buildFiltersRow() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.55),
        border: const Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.start,
          children: [
            _buildFilterChip(
              'النوع',
              _selectedType,
              _selectedType,
              _types,
              (v) => setState(() => _selectedType = v),
            ),
            _buildFilterChip(
              'التصنيف',
              _selectedGenre,
              _selectedGenre,
              _genres,
              (v) => setState(() => _selectedGenre = v),
            ),
            _buildFilterChip(
              'السنة',
              _selectedYear,
              _selectedYear,
              _years,
              (v) => setState(() => _selectedYear = v),
            ),
            _buildFilterChip(
              'الدولة',
              _selectedCountry,
              _selectedCountry,
              _countries,
              (v) => setState(() => _selectedCountry = v),
            ),
            _buildFilterChip(
              'العمر',
              _selectedAgeRate,
              _selectedAgeRate,
              _ageRates,
              (v) => setState(() => _selectedAgeRate = v),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppLoader(),
            SizedBox(height: 14),
            Text(
              'جارٍ تحميل المحتوى…',
              style: TextStyle(
                color: AppColors.textSecondary,
                fontFamily: 'ThmanyahSans',
                fontSize: 13,
              ),
            ),
          ],
        ),
      );
    }

    if (_results.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              CupertinoIcons.film,
              size: 64,
              color: Colors.white.withValues(alpha: 0.2),
            ),
            const SizedBox(height: 16),
            const Text(
              'لا توجد نتائج',
              style: TextStyle(
                color: AppColors.textSecondary,
                fontFamily: 'ThmanyahSans',
                fontSize: 16,
              ),
            ),
          ],
        ),
      );
    }

    // Keep poster sizing in sync with the actual pane width. In HomePage's
    // tablet layout the pane is narrower than the physical display, so using
    // MediaQuery here could produce rows wider than their parent.
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        final cardWidth = AppSizes.posterWidth(context);
        final cardHeight = AppSizes.posterHeight(context);
        final gaps = context.dp(7.0);
        final perRow = ((availableWidth + gaps) / (cardWidth + gaps))
            .floor()
            .clamp(1, 12);
        final usedWidth = perRow * cardWidth + (perRow - 1) * gaps;
        final sidePadding = ((availableWidth - usedWidth) / 2).clamp(0.0, 24.0);
        final rowCount = (_results.length + perRow - 1) ~/ perRow;

        return ListView.builder(
          controller: _scrollController,
          padding: EdgeInsetsDirectional.only(
            start: sidePadding,
            end: sidePadding,
            top: context.dp(20.0),
            bottom: context.dp(80.0),
          ),
          physics: const BouncingScrollPhysics(),
          itemCount: rowCount + (_isLoadingMore ? 1 : 0),
          itemBuilder: (context, rowIndex) {
            if (rowIndex >= rowCount) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: AppLoader(size: AppLoader.medium)),
              );
            }

            final start = rowIndex * perRow;
            final end = (start + perRow).clamp(0, _results.length);
            return Padding(
              padding: EdgeInsets.only(bottom: gaps),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = start; i < end; i++) ...[
                    if (i > start) SizedBox(width: gaps),
                    SizedBox(
                      width: cardWidth,
                      height: cardHeight,
                      child: _buildItemCard(_results[i]),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // Embedded mode (inside HomePage)
    if (widget.embedded) {
      return ColoredBox(
        color: AppColors.background,
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Column(
            children: [
              SizedBox(height: MediaQuery.of(context).padding.top + 56.0),
              _buildFiltersRow(),
              Expanded(child: _buildContent()),
            ],
          ),
        ),
      );
    }

    // Standalone page
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: Column(
          children: [
            // Header
            Container(
              decoration: BoxDecoration(
                color: AppColors.background.withValues(alpha: 0.96),
                border: const Border(
                  bottom: BorderSide(color: AppColors.border, width: 0.5),
                ),
              ),
              padding: EdgeInsets.fromLTRB(
                16,
                MediaQuery.of(context).padding.top + 12,
                16,
                8,
              ),
              child: Row(
                children: [
                  const AppBackButton(),
                  const Expanded(
                    child: Center(
                      child: Text(
                        'تصفح',
                        style: TextStyle(
                          color: Colors.white,
                          fontFamily: 'ThmanyahSans',
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 40),
                ],
              ),
            ),
            // Filters
            _buildFiltersRow(),
            // Content
            Expanded(child: _buildContent()),
          ],
        ),
      ),
    );
  }
}
