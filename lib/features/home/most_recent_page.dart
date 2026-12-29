import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/features/details/details_page.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/widgets/shared_movie_card.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';

class MostRecentPage extends StatefulWidget {
  final FaselService service;
  final UserProfile? profile;
  final bool embedded;

  const MostRecentPage({
    super.key,
    required this.service,
    this.profile,
    this.embedded = false,
  });

  @override
  State<MostRecentPage> createState() => _MostRecentPageState();
}

class _MostRecentPageState extends State<MostRecentPage> {
  // Types: movies, tv, episodes
  String _selectedType = 'movies';
  // Subtypes: all, foreign, dubbed, hindi, asian, anime
  String _selectedSubType = 'all';

  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  int _page = 1;
  int _loadId = 0; // Async guard
  List<Movie> _content = [];
  String? _errorMessage;
  final ScrollController _scrollController = ScrollController();

  final Map<String, String> _subTypeLabels = {
    'all': 'الجميع',
    'foreign': 'الأجنبية',
    'dubbed': 'المدبلجة',
    'hindi': 'الهندية',
    'asian': 'الآسيوية',
    'anime': 'الأنمي',
  };

  // Define available subtypes for each type
  Map<String, List<String>> get _availableSubTypes {
    if (_selectedType == 'episodes') {
      return {
        'episodes': ['all'],
      };
    }
    // Assume Movies and Series have similar categories
    return {
      'movies': ['all', 'foreign', 'dubbed', 'hindi', 'asian', 'anime'],
      'tv': ['all', 'foreign', 'asian', 'anime'], // Adjusted guess for TV
    };
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadData();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 400 &&
        !_isLoading &&
        !_isLoadingMore &&
        _hasMore) {
      _loadMoreData();
    }
  }

  Future<void> _loadData() async {
    final int currentLoadId = ++_loadId;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _content = [];
      _page = 1;
      _hasMore = true;
    });

    try {
      final results = await widget.service.fetchMostRecent(
        type: _selectedType,
        subType: _selectedSubType,
        page: _page,
      );

      if (mounted && currentLoadId == _loadId) {
        setState(() {
          _content = results;
          _isLoading = false;
          if (results.length < 15) {
            _hasMore = false;
          }
        });
      }
    } catch (e) {
      if (mounted && currentLoadId == _loadId) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'حدث خطأ أثناء التحميل: $e';
        });
      }
    }
  }

  Future<void> _loadMoreData() async {
    final int currentLoadId = ++_loadId;
    setState(() => _isLoadingMore = true);

    try {
      final results = await widget.service.fetchMostRecent(
        type: _selectedType,
        subType: _selectedSubType,
        page: _page + 1,
      );

      if (mounted && currentLoadId == _loadId) {
        setState(() {
          _page++;
          _content.addAll(results);
          _isLoadingMore = false;
          if (results.length < 15) {
            _hasMore = false;
          }
        });
      }
    } catch (_) {
      if (mounted && currentLoadId == _loadId) {
        setState(() => _isLoadingMore = false);
      }
    }
  }

  void _onTypeChanged(String type) {
    if (_selectedType == type) return;
    setState(() {
      _selectedType = type;
      _selectedSubType = 'all'; // Reset subtype when switching main type
    });
    _loadData();
  }

  void _onSubTypeChanged(String subType) {
    if (_selectedSubType == subType) return;
    setState(() {
      _selectedSubType = subType;
    });
    _loadData();
  }

  Widget _buildTypeTab(String typeKey, String label) {
    final isSelected = _selectedType == typeKey;
    final screenWidth = MediaQuery.of(context).size.width;
    final double dynamicFontSize = screenWidth < 600 ? 16 : 20;

    return GestureDetector(
      onTap: () => _onTypeChanged(typeKey),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          border: isSelected
              ? const Border(
                  bottom: BorderSide(color: AppColors.primary, width: 3),
                )
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.white : Colors.white60,
            fontFamily: 'ThmanyahSans',
            fontSize: dynamicFontSize,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _buildSubTypeChip(String key) {
    final label = _subTypeLabels[key] ?? key;
    final isSelected = _selectedSubType == key;
    final screenWidth = MediaQuery.of(context).size.width;
    // Dynamic font size: Increased for better readability on small screens
    final double dynamicFontSize = screenWidth < 600 ? 14 : 18;
    final double horizontalPadding = screenWidth < 600 ? 12 : 18;
    final double verticalPadding = screenWidth < 600 ? 6 : 10;

    return GestureDetector(
      onTap: () => _onSubTypeChanged(key),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: horizontalPadding,
          vertical: verticalPadding,
        ),
        margin: const EdgeInsets.only(left: 6, bottom: 6),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.surfaceElevated : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected
                ? Colors.white.withValues(alpha: 0.55)
                : AppColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: Colors.white,
            fontFamily: 'ThmanyahSans',
            fontSize: dynamicFontSize,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _buildContentGrid() {
    if (_isLoading) {
      return const Expanded(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppLoader(),
              SizedBox(height: 14),
              Text(
                'جارٍ تحميل أحدث الإضافات…',
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontFamily: 'ThmanyahSans',
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              CupertinoIcons.exclamationmark_triangle,
              color: AppColors.accent,
            ),
            const SizedBox(height: 8),
            Text(
              _errorMessage!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontFamily: 'ThmanyahSans',
                fontSize: 13,
              ),
            ),
            CupertinoButton(
              color: AppColors.surfaceElevated,
              onPressed: _loadData,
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
      );
    }

    if (_content.isEmpty) {
      return const Center(
        child: Text(
          'لا توجد نتائج',
          style: TextStyle(
            color: AppColors.textSecondary,
            fontFamily: 'ThmanyahSans',
          ),
        ),
      );
    }

    return GridView.builder(
      controller: _scrollController,
      padding: EdgeInsets.only(
        left: context.dp(20.0),
        right: context.dp(20.0),
        top: context.dp(12.0),
        bottom: context.dp(80.0),
      ),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: AppSizes.posterColumns(
          context,
          horizontalPadding: context.dp(16.0),
          spacing: context.gridSpacing,
        ),
        childAspectRatio: AppSizes.posterAspectRatio,
        crossAxisSpacing: context.gridSpacing,
        mainAxisSpacing: context.gridSpacing,
      ),
      itemCount: _content.length + (_isLoadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= _content.length) {
          return const Center(child: AppLoader(size: AppLoader.medium));
        }
        final movie = _content[index];
        final isEpisode = _selectedType == 'episodes';

        return GestureDetector(
          onTap: () async {
            if (_selectedType == 'episodes' ||
                (movie.contentUrl.contains('/watch/') &&
                    movie.contentUrl.contains('playback='))) {
              Navigator.push(
                context,
                CupertinoPageRoute(
                  builder: (_) => SharedMovieCard.playerFor(
                    service: widget.service,
                    movie: movie,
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
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: AppColors.surface,
              border: Border.all(color: AppColors.border, width: 0.5),
              image: DecorationImage(
                image: CachedNetworkImageProvider(movie.imageUrl),
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: isEpisode
                ? Stack(
                    children: [
                      // Gradient for text visibility removed
                      Positioned(
                        top: 0,
                        right: 0,
                        left: 0,
                        height: 60,
                        child: Container(
                          decoration: const BoxDecoration(
                            color: Colors.transparent,
                          ),
                        ),
                      ),
                      // The Text Overlay
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 70),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.6),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.3),
                              width: 0.5,
                            ),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            _filterArabicOnly(movie.title),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 8, // Reduced from 10 for better fit
                              fontWeight: FontWeight.w500,
                            ),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  )
                : null,
          ),
        );
      },
    );
  }

  String _filterArabicOnly(String input) {
    // Keep only Arabic characters, numbers, and spaces
    String clean = input.replaceAll(
      RegExp(r'[^\u0600-\u06FF\u0750-\u077F0-9\s]'),
      '',
    );
    // Clean up extra whitespace
    clean = clean.replaceAll(RegExp(r'\s+'), ' ').trim();
    return clean.isEmpty ? input : clean;
  }

  @override
  Widget build(BuildContext context) {
    // Determine subtypes available
    final currentSubTypes = _availableSubTypes[_selectedType] ?? ['all'];

    final content = Directionality(
      textDirection: TextDirection.rtl,
      child: Column(
        children: [
          SizedBox(
            height: MediaQuery.of(context).size.width < 600
                ? 115
                : 100, // Responsive top spacing
          ),
          // Main Tabs
          Container(
            width: double.infinity,
            decoration: const BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Colors.white12, width: 1),
              ),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              physics: const BouncingScrollPhysics(),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildTypeTab('movies', 'الافلام'),
                  const SizedBox(width: 8),
                  _buildTypeTab('tv', 'المسلسلات'),
                  const SizedBox(width: 8),
                  _buildTypeTab('episodes', 'الحلقات'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Sub Tabs
          if (currentSubTypes.length > 1)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                alignment: WrapAlignment.start,
                children: currentSubTypes
                    .map((key) => _buildSubTypeChip(key))
                    .toList(),
              ),
            ),
          const SizedBox(height: 12),
          // Content
          Expanded(child: _buildContentGrid()),
        ],
      ),
    );

    if (widget.embedded) {
      return ColoredBox(color: AppColors.background, child: content);
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        automaticallyImplyLeading: false,
        flexibleSpace: ClipRRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.background.withValues(alpha: 0.82),
                border: const Border(
                  bottom: BorderSide(color: AppColors.border, width: 0.5),
                ),
              ),
            ),
          ),
        ),
        elevation: 0,
        leading: const AppBackButton(),
        title: const Text(
          'احدث الاضافات',
          style: TextStyle(
            color: Colors.white,
            fontFamily: 'ThmanyahSans',
            fontWeight: FontWeight.w700,
          ),
        ),
        centerTitle: true,
      ),
      body: content,
    );
  }
}
