import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/widgets/shared_movie_card.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';

class AiRecommendationsPage extends StatefulWidget {
  final FaselService service;
  final UserProfile? profile;
  final bool embedded;

  const AiRecommendationsPage({
    super.key,
    required this.service,
    this.profile,
    this.embedded = false,
  });

  @override
  State<AiRecommendationsPage> createState() => _AiRecommendationsPageState();
}

class _AiRecommendationsPageState extends State<AiRecommendationsPage>
    with SingleTickerProviderStateMixin {
  bool _isLoading = false; // Do not auto-run on open
  bool _hasGenerated = false;
  bool _isRecalculating = false;
  List<Movie> _recommendedMovies = [];
  List<Movie> _recommendedSeries = [];
  Map<String, double> _tasteProfile = {};

  // Selection states
  String _selectedType = 'الكل';
  String _selectedGenre = 'الكل';

  final List<String> _typesList = [
    'الكل',
    'أفلام',
    'مسلسلات',
    'برامج تلفزيونية',
    'أنمي',
  ];
  final List<String> _genresList = [
    'الكل',
    'أكشن',
    'مغامرة',
    'دراما',
    'كوميدي',
    'رعب',
    'خيال علمي',
    'رومانسية',
    'عائلي',
  ];

  AnimationController? _bgController;

  @override
  void initState() {
    super.initState();
    _bgController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    )..repeat();
  }

  @override
  void dispose() {
    _bgController?.dispose();
    super.dispose();
  }

  bool _isSeries(Movie candidate) {
    return candidate.dataType == 'series' ||
        candidate.dataType == 'anime' ||
        candidate.contentUrl.contains('/series/') ||
        candidate.contentUrl.contains('/anime/');
  }

  Future<void> _generateRecommendations() async {
    setState(() {
      _isLoading = true;
      _isRecalculating = true;
    });

    try {
      // 1. Fetch candidate pool
      final pool = <Movie>[];

      final dataResults = await Future.wait([
        widget.service.fetchMoviesPageData().catchError(
          (_) => <SliderSection>[],
        ),
        widget.service.fetchSeriesPageData().catchError(
          (_) => <SliderSection>[],
        ),
        widget.service.fetchHomeData().catchError((_) => <SliderSection>[]),
        widget.service.fetchHomeFeaturedContent().catchError(
          (_) => <FeaturedContent>[],
        ),
      ]);

      final movieSections = dataResults[0] as List<SliderSection>;
      final seriesSections = dataResults[1] as List<SliderSection>;
      final homeSections = dataResults[2] as List<SliderSection>;
      final featuredContent = dataResults[3] as List<FeaturedContent>;

      for (final sec in movieSections) {
        pool.addAll(sec.initialMovies);
      }
      for (final sec in seriesSections) {
        pool.addAll(sec.initialMovies);
      }
      for (final sec in homeSections) {
        pool.addAll(sec.initialMovies);
      }

      final sectionsToFetch = [
        ...movieSections.take(3),
        ...seriesSections.take(3),
        ...homeSections.take(3),
      ];
      final fetchFutures = <Future<List<Movie>>>[];
      for (final sec in sectionsToFetch) {
        if (sec.initialMovies.isEmpty) {
          fetchFutures.add(
            widget.service
                .fetchSectionContent(sec.requestKey)
                .catchError((_) => <Movie>[]),
          );
        }
      }
      if (fetchFutures.isNotEmpty) {
        final fetchedSectionMovies = await Future.wait(fetchFutures);
        for (final list in fetchedSectionMovies) {
          pool.addAll(list);
        }
      }

      for (final feat in featuredContent) {
        pool.add(
          Movie(
            title: feat.title,
            imageUrl: feat.backdropUrl,
            contentUrl: feat.contentUrl,
            dataType: feat.contentType,
          ),
        );
      }

      // Filter candidates pool based on user Type selection
      var filteredPool = pool;
      if (_selectedType != 'الكل') {
        filteredPool = pool.where((movie) {
          final type = movie.dataType?.toLowerCase() ?? '';
          if (_selectedType == 'أفلام') {
            return type == 'movie' || type == 'movies' || (!_isSeries(movie));
          } else if (_selectedType == 'مسلسلات') {
            return type == 'series';
          } else if (_selectedType == 'برامج تلفزيونية') {
            return type == 'show' ||
                type == 'shows' ||
                movie.contentUrl.contains('/show/');
          } else if (_selectedType == 'أنمي') {
            return type == 'anime' || movie.contentUrl.contains('/anime/');
          }
          return true;
        }).toList();
      }

      final Map<String, List<String>> genreKeywords = {
        'أكشن': ['أكشن', 'action', 'قتال', 'حركة'],
        'مغامرة': ['مغامر', 'adventure', 'رحلة'],
        'دراما': ['دراما', 'drama', 'حزين', 'مأساة'],
        'كوميدي': ['كوميد', 'comedy', 'ضحك', 'مضحك', 'funny'],
        'رعب': ['رعب', 'horror', 'مخيف', 'scary', 'وحش'],
        'خيال علمي': ['خيال علمي', 'sci-fi', 'space', 'فضاء', 'تكنولوجيا'],
        'رومانسية': ['رومانس', 'رومانسي', 'romance', 'love', 'حب'],
        'عائلي': ['عائلي', 'family', 'أطفال', 'kids'],
      };

      if (_selectedGenre != 'الكل') {
        filteredPool = filteredPool.where((movie) {
          final hasGenre = movie.genres.any((g) => g.contains(_selectedGenre));
          final titleLower = movie.title.toLowerCase();
          final hasKeyword =
              genreKeywords[_selectedGenre]?.any(
                (k) => titleLower.contains(k),
              ) ??
              false;
          return hasGenre || hasKeyword;
        }).toList();
      }

      // 2. Generate recommendations locally
      final result = await RecommendationEngine.buildRecommendations(
        service: widget.service,
        poolCandidates: filteredPool,
      );

      if (mounted) {
        setState(() {
          _recommendedMovies = result.recommendedMovies;
          _recommendedSeries = result.recommendedSeries;
          _tasteProfile = result.tasteProfile;
          _isLoading = false;
          _isRecalculating = false;
          _hasGenerated = true;
        });
      }
    } catch (e) {
      debugPrint('Error generating AI recommendations: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isRecalculating = false;
        });
      }
    }
  }

  Future<void> _handleRecalculate() async {
    setState(() => _isRecalculating = true);
    await _generateRecommendations();
  }

  Widget _buildTasteProfile() {
    if (_tasteProfile.isEmpty) return const SizedBox.shrink();

    final sortedGenres = _tasteProfile.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topGenres = sortedGenres.take(4).toList();

    final isSmallScreen = MediaQuery.of(context).size.width < 600;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const ShaderMask(
                shaderCallback: _brandShader,
                child: Icon(
                  CupertinoIcons.sparkles,
                  color: Colors.white,
                  size: 22,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'تفضيلات المشاهدة',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: isSmallScreen ? 16 : 19,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.5,
                ),
              ),
              const Spacer(),
              if (_isRecalculating)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: AppLoader(size: AppLoader.tiny, centered: false),
                )
              else
                GestureDetector(
                  onTap: _handleRecalculate,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.05),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      CupertinoIcons.refresh,
                      color: Colors.white70,
                      size: 20,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),
          ...topGenres.map((entry) {
            final double percentage = entry.value;
            return Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        entry.key,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        '${(percentage * 100).toStringAsFixed(0)}%',
                        style: const TextStyle(
                          color: Color(0xFF00B0FF),
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      height: 6,
                      width: double.infinity,
                      color: Colors.white.withValues(alpha: 0.08),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: FractionallySizedBox(
                          widthFactor: percentage,
                          child: Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                colors: [Color(0xFFFF4081), Color(0xFF00B0FF)],
                                begin: Alignment.centerRight,
                                end: Alignment.centerLeft,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  static Shader _brandShader(Rect bounds) {
    return const LinearGradient(
      colors: [Color(0xFFFF4081), Color(0xFF00B0FF)],
    ).createShader(bounds);
  }

  Widget _buildEmptyState() {
    final isSmallScreen = MediaQuery.of(context).size.width < 600;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              CupertinoIcons.sparkles,
              size: 56,
              color: Colors.white30,
            ),
            const SizedBox(height: 16),
            Text(
              'لا توجد بيانات كافية للاقتراح',
              style: TextStyle(
                color: Colors.white,
                fontSize: isSmallScreen ? 16 : 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'شاهد بعض الأفلام والمسلسلات أو أضف أعمالًا إلى قائمتك للحصول على اقتراحات تستند إلى اهتماماتك.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white60,
                fontSize: 13,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 32),
            CupertinoButton(
              color: const Color(0xFFFFC107),
              borderRadius: BorderRadius.circular(30),
              onPressed: () {
                setState(() {
                  _hasGenerated = false;
                });
              },
              child: const Text(
                'تغيير الاختيارات والفلاتر',
                style: TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCustomChip({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(30),
          gradient: isSelected
              ? const LinearGradient(
                  colors: [Color(0xFFFF4081), Color(0xFF00B0FF)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                )
              : null,
          color: isSelected ? null : Colors.white.withValues(alpha: 0.04),
          border: Border.all(
            color: isSelected
                ? Colors.transparent
                : Colors.white.withValues(alpha: 0.1),
            width: 1,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: const Color(0xFFFF4081).withValues(alpha: 0.2),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                  BoxShadow(
                    color: const Color(0xFF00B0FF).withValues(alpha: 0.2),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : [],
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.white : Colors.white70,
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildSetupView() {
    return SingleChildScrollView(
      padding: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top + 68.0,
        bottom: 60,
        left: 24,
        right: 24,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Column(
              children: [
                ShaderMask(
                  shaderCallback: _brandShader,
                  child: const Icon(
                    CupertinoIcons.sparkles,
                    color: Colors.white,
                    size: 48,
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'اقتراحات للمشاهدة',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.5,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'حدّد نوع المحتوى والتصنيف لعرض اقتراحات تستند إلى تفضيلاتك وسجل مشاهدتك',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: 12,
                    height: 1.4,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),

          // Section 1: Type Selection
          Row(
            children: [
              Container(
                width: 3.0,
                height: 14,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFF4081), Color(0xFF00B0FF)],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'نوع المحتوى المفضل',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 10,
            children: _typesList.map((type) {
              return _buildCustomChip(
                label: type,
                isSelected: _selectedType == type,
                onTap: () => setState(() => _selectedType = type),
              );
            }).toList(),
          ),

          const SizedBox(height: 24),

          // Section 2: Genre Selection
          Row(
            children: [
              Container(
                width: 3.0,
                height: 14,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFF4081), Color(0xFF00B0FF)],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'التصنيف',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 10,
            children: _genresList.map((genre) {
              return _buildCustomChip(
                label: genre,
                isSelected: _selectedGenre == genre,
                onTap: () => setState(() => _selectedGenre = genre),
              );
            }).toList(),
          ),

          const SizedBox(height: 36),

          // Action Button
          GestureDetector(
            onTap: _generateRecommendations,
            child: Container(
              width: double.infinity,
              height: 46,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(30),
                gradient: const LinearGradient(
                  colors: [Color(0xFFFF4081), Color(0xFF00B0FF)],
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFFFF4081).withValues(alpha: 0.3),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                  BoxShadow(
                    color: const Color(0xFF00B0FF).withValues(alpha: 0.3),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: const Center(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      CupertinoIcons.sparkles,
                      color: Colors.white,
                      size: 18,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'عرض الاقتراحات',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResultsView() {
    final List<Movie> results = [];
    results.addAll(_recommendedMovies);
    results.addAll(_recommendedSeries);

    final uniqueResults = <String, Movie>{};
    for (final m in results) {
      final id = FaselService.extractIdFromUrl(m.contentUrl);
      if (id != null) uniqueResults[id] = m;
    }
    final resultsList = uniqueResults.values.toList();

    final size = MediaQuery.of(context).size;
    final int crossAxisCount = size.width > 900
        ? 5
        : (size.width > 600 ? 4 : 3);
    final double childAspectRatio = AppSizes.posterAspectRatio;

    return SingleChildScrollView(
      padding: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top + 76.0,
        bottom: 80,
        left: 16,
        right: 16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTasteProfile(),
          const SizedBox(height: 16),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'الاقتراحات',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              TextButton.icon(
                onPressed: () {
                  setState(() {
                    _hasGenerated = false;
                  });
                },
                icon: const Icon(
                  CupertinoIcons.slider_horizontal_3,
                  color: Color(0xFFFFC107),
                  size: 16,
                ),
                label: const Text(
                  'تعديل الفلاتر',
                  style: TextStyle(
                    color: Color(0xFFFFC107),
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          resultsList.isEmpty
              ? _buildEmptyState()
              : GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: crossAxisCount,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 14,
                    childAspectRatio: childAspectRatio,
                  ),
                  itemCount: resultsList.length,
                  itemBuilder: (context, index) {
                    return SharedMovieCard(
                      movie: resultsList[index],
                      service: widget.service,
                      profile: widget.profile,
                      showTitleOverlay: true,
                    );
                  },
                ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget bodyContent;
    if (_isLoading) {
      bodyContent = const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppLoader(),
            SizedBox(height: 20),
            Text(
              'جارٍ إعداد الاقتراحات…',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 14.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      );
    } else {
      bodyContent = _hasGenerated ? _buildResultsView() : _buildSetupView();
    }

    final controller = _bgController;

    final Widget animatedBackgroundWithBody = Stack(
      children: [
        Positioned.fill(
          child: controller == null
              ? Container(color: const Color(0xFF09090B))
              : AnimatedBuilder(
                  animation: controller,
                  builder: (context, child) {
                    final angle = controller.value * 2 * math.pi;
                    final alignment = Alignment(
                      math.cos(angle) * 0.8,
                      math.sin(angle) * 0.8,
                    );
                    final oppositeAlignment = Alignment(
                      -math.cos(angle) * 0.8,
                      -math.sin(angle) * 0.8,
                    );

                    return Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: alignment,
                          end: oppositeAlignment,
                          colors: [
                            const Color(0xFFFF4081).withValues(alpha: 0.30),
                            const Color(0xFF00B0FF).withValues(alpha: 0.30),
                          ],
                          stops: const [0.0, 1.0],
                        ),
                      ),
                    );
                  },
                ),
        ),
        Positioned.fill(child: bodyContent),
      ],
    );

    final pageTheme = Theme.of(context).copyWith(
      textTheme: Theme.of(context).textTheme.apply(fontFamily: 'ThmanyahSans'),
    );

    if (widget.embedded) {
      return Theme(data: pageTheme, child: animatedBackgroundWithBody);
    }

    return Theme(
      data: pageTheme,
      child: Scaffold(
        backgroundColor: Colors.black,
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          automaticallyImplyLeading: false,
          elevation: 0,
          leading: const AppBackButton(),
          title: const Text('اقتراحات لك'),
          centerTitle: true,
        ),
        body: animatedBackgroundWithBody,
      ),
    );
  }
}
