import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';
import 'package:fasel_plus/core/widgets/responsive_widgets.dart';
import 'package:fasel_plus/features/details/details_page.dart';

enum _SearchSource { faselPlus, shooflive }

class SearchPage extends StatefulWidget {
  final FaselService service;
  final UserProfile? profile;
  const SearchPage({super.key, required this.service, this.profile});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scroll = ScrollController();
  List<Movie> _results = [];
  bool _isLoading = false;
  bool _hasSearched = false;
  _SearchSource? _searchSource;
  bool _sourceSelectionRequired = false;
  String? _searchError;

  /// Monotonic id so a slow earlier response can never overwrite a newer one.
  int _requestId = 0;

  String _activeQuery = '';
  int _page = 0;
  double _lastLoadOffset = 0;
  bool _isLoadingMore = false;
  bool _hasMore = true;

  /// The provider caps the number of pages per search.
  static const int _maxPages = 4;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    // Only past the first screen, and only once per ~400 px of travel, so one
    // fling cannot fire several page requests back to back.
    if (position.pixels < position.maxScrollExtent - 600) return;
    if ((position.pixels - _lastLoadOffset).abs() < 400) return;
    _lastLoadOffset = position.pixels;
    _loadMore();
  }

  Future<List<Movie>> _searchPage(
    String query,
    _SearchSource source,
    int page,
  ) => switch (source) {
    _SearchSource.faselPlus => widget.service.search(query, page: page),
    _SearchSource.shooflive => widget.service.searchShooflive(
      query,
      page: page,
    ),
  };

  void _selectSearchSource(_SearchSource? source) {
    if (source == _searchSource) return;
    _requestId++;
    setState(() {
      _searchSource = source;
      _sourceSelectionRequired = false;
      _searchError = null;
      _activeQuery = '';
      _results = [];
      _hasSearched = false;
      _isLoading = false;
      _isLoadingMore = false;
      _page = 0;
      _hasMore = true;
    });
  }

  Future<void> _doSearch() async {
    final query = _controller.text.trim();
    if (query.isEmpty) return;
    final source = _searchSource;
    if (source == null) {
      setState(() {
        _sourceSelectionRequired = true;
        _searchError = null;
      });
      return;
    }
    _focusNode.unfocus();

    final id = ++_requestId;
    setState(() {
      _activeQuery = query;
      _isLoading = true;
      _isLoadingMore = false;
      _hasSearched = true;
      _sourceSelectionRequired = false;
      _searchError = null;
      _results = [];
      _page = 0;
      _hasMore = true;
      _lastLoadOffset = 0;
    });

    try {
      final first = await _searchPage(query, source, 1);
      if (!mounted || id != _requestId) return;
      setState(() {
        _results = first;
        _isLoading = false;
        _page = 1;
        // The live Shooflive search page does not expose a verified next page.
        _hasMore = source == _SearchSource.faselPlus && first.isNotEmpty;
      });
    } catch (_) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _results = [];
        _isLoading = false;
        _hasMore = false;
        _searchError = 'تعذر الاتصال بمصدر البحث. حاول مرة أخرى.';
      });
    }
  }

  /// Appends the next page. De-duplicated, since pages can overlap.
  Future<bool> _loadMore() async {
    if (_isLoading || _isLoadingMore || !_hasMore) return false;
    if (_page >= _maxPages) {
      setState(() => _hasMore = false);
      return false;
    }
    final query = _activeQuery;
    final source = _searchSource;
    if (query.isEmpty || source == null) return false;

    final id = _requestId;
    setState(() => _isLoadingMore = true);

    final nextPage = _page + 1;
    try {
      final more = await _searchPage(query, source, nextPage);
      if (!mounted || id != _requestId) return false;

      setState(() {
        _isLoadingMore = false;
        if (more.isEmpty) {
          _hasMore = false;
        } else {
          final seen = _results.map((m) => m.contentUrl).toSet();
          final fresh = more
              .where((m) => !seen.contains(m.contentUrl))
              .toList();
          if (fresh.isEmpty) {
            _hasMore = false;
          } else {
            _results = [..._results, ...fresh];
            _page = nextPage;
          }
        }
      });
      return true;
    } catch (_) {
      if (!mounted || id != _requestId) return false;
      setState(() {
        _isLoadingMore = false;
        _hasMore = false;
        _searchError = 'تعذر تحميل المزيد من النتائج.';
      });
      return false;
    }
  }

  void _clearSearch() {
    _requestId++;
    _controller.clear();
    setState(() {
      _activeQuery = '';
      _isLoadingMore = false;
      _results = [];
      _hasSearched = false;
      _isLoading = false;
      _sourceSelectionRequired = false;
      _searchError = null;
      _page = 0;
      _hasMore = true;
    });
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            // Apple TV Style Search Bar
            Container(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  // Back Button
                  const AppBackButton(),
                  const SizedBox(width: 8),
                  // Search Field
                  Expanded(
                    child: Container(
                      height: 44,
                      decoration: BoxDecoration(
                        color: const Color(0xFF1C1C1E),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: CupertinoTextField(
                        controller: _controller,
                        focusNode: _focusNode,
                        autofocus: true,
                        placeholder: 'ابحث عن أفلام، مسلسلات...',
                        placeholderStyle: TextStyle(
                          color: Colors.white.withValues(alpha: 0.4),
                          fontSize: 16,
                        ),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                        ),
                        prefix: const Padding(
                          padding: EdgeInsets.only(right: 12),
                          child: Icon(
                            CupertinoIcons.search,
                            color: CupertinoColors.systemGrey,
                            size: 20,
                          ),
                        ),
                        suffix: _controller.text.isNotEmpty
                            ? CupertinoButton(
                                padding: const EdgeInsets.only(left: 8),
                                onPressed: _clearSearch,
                                child: const Icon(
                                  CupertinoIcons.xmark_circle_fill,
                                  color: CupertinoColors.systemGrey,
                                  size: 18,
                                ),
                              )
                            : null,
                        decoration: null,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        onSubmitted: (_) => _doSearch(),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Search Button
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    onPressed: _doSearch,
                    child: const Text(
                      'بحث',
                      style: TextStyle(
                        color: Color(0xFFFFC107),
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(20, 0, 20, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'مصدر البحث',
                    textAlign: TextAlign.start,
                    style: TextStyle(
                      color: CupertinoColors.systemGrey,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Align(
                    alignment: Alignment.centerRight,
                    child: SizedBox(
                      width: 250,
                      child: CupertinoSlidingSegmentedControl<_SearchSource>(
                        groupValue: _searchSource,
                        backgroundColor: const Color(0xFF1C1C1E),
                        thumbColor: const Color(0xFF484848),
                        padding: const EdgeInsets.all(2),
                        proportionalWidth: true,
                        children: const {
                          _SearchSource.faselPlus: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            child: Text(
                              'أجنبي',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          _SearchSource.shooflive: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            child: Text(
                              'مسلسلات وأفلام تركية وعربية',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        },
                        onValueChanged: _selectSearchSource,
                      ),
                    ),
                  ),
                  if (_sourceSelectionRequired) ...[
                    const SizedBox(height: 6),
                    const Text(
                      'اختر مصدر البحث أولاً',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFFFFC107), fontSize: 13),
                    ),
                  ],
                ],
              ),
            ),

            Expanded(
              child: _isLoading
                  ? const Center(child: AppLoader())
                  : _results.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            _hasSearched
                                ? CupertinoIcons.search
                                : CupertinoIcons.search,
                            size: 64,
                            color: Colors.white24,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            _searchError ??
                                (_hasSearched
                                    ? 'لا توجد نتائج بحث لـ "${_controller.text}"'
                                    : _searchSource == null
                                    ? 'اختر مصدر البحث ثم ابحث عن المحتوى'
                                    : 'ابحث عن الأفلام والمسلسلات المفضلة لديك'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: CupertinoColors.systemGrey,
                              fontSize: 17,
                            ),
                          ),
                          if (_searchError != null)
                            CupertinoButton(
                              onPressed: _doSearch,
                              child: const Text(
                                'إعادة المحاولة',
                                style: TextStyle(color: AppColors.primary),
                              ),
                            ),
                        ],
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsetsDirectional.only(
                            start: 20.0,
                            end: 20.0,
                            top: 16.0,
                            bottom: 8.0,
                          ),
                          child: Row(
                            children: [
                              const Text(
                                'نتائج البحث',
                                style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 9),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceElevated,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  '${_results.length}',
                                  style: const TextStyle(
                                    color: AppColors.primary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_searchError != null)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: 20,
                              end: 20,
                              bottom: 4,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _searchError!,
                                    style: const TextStyle(
                                      color: AppColors.primaryMuted,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                CupertinoButton(
                                  padding: const EdgeInsetsDirectional.only(
                                    start: 8,
                                    end: 0,
                                    top: 2,
                                    bottom: 2,
                                  ),
                                  onPressed: _doSearch,
                                  child: const Text(
                                    'إعادة البحث',
                                    style: TextStyle(
                                      color: AppColors.primary,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        Expanded(
                          child: SingleChildScrollView(
                            controller: _scroll,
                            physics: const BouncingScrollPhysics(),
                            child: Padding(
                              padding: EdgeInsetsDirectional.only(
                                top: context.dp(12.0),
                                bottom: context.dp(80.0),
                              ),
                              // Same fixed-size poster layout the browse page
                              // uses, so a result card and an explore card are
                              // the same size instead of merely close.
                              child: Builder(
                                builder: (context) {
                                  final landscapeArtwork =
                                      _results.first.source ==
                                      ContentSource.shooflive;
                                  final insets = MediaQuery.paddingOf(context);
                                  final sidePadding = context.dp(12.0);
                                  final availableWidth =
                                      MediaQuery.sizeOf(context).width -
                                      insets.horizontal -
                                      sidePadding * 2;
                                  final gaps = landscapeArtwork
                                      ? context.gridSpacing
                                      : context.dp(9.0);
                                  final perRow = landscapeArtwork
                                      ? ((availableWidth + gaps) /
                                                (AppSizes.rowPosterWidth(
                                                          context,
                                                        ) *
                                                        1.25 +
                                                    gaps))
                                            .floor()
                                            .clamp(2, 12)
                                            .toInt()
                                      : AppSizes.posterPerRow(context);
                                  final cardWidth = landscapeArtwork
                                      ? (availableWidth - gaps * (perRow - 1)) /
                                            perRow
                                      : AppSizes.posterWidth(context);
                                  final cardHeight = landscapeArtwork
                                      ? cardWidth /
                                            PosterCard.landscapeAspectRatio
                                      : AppSizes.posterHeight(context);
                                  final rowCount =
                                      (_results.length + perRow - 1) ~/ perRow;
                                  return ListView.builder(
                                    shrinkWrap: true,
                                    physics:
                                        const NeverScrollableScrollPhysics(),
                                    itemCount:
                                        rowCount + (_isLoadingMore ? 1 : 0),
                                    itemBuilder: (context, rowIndex) {
                                      // Trailing slot: the next page is on
                                      // its way.
                                      if (rowIndex >= rowCount) {
                                        return const Padding(
                                          padding: EdgeInsets.symmetric(
                                            vertical: 20,
                                          ),
                                          child: Center(
                                            child: AppLoader(
                                              size: AppLoader.small,
                                            ),
                                          ),
                                        );
                                      }
                                      final start = rowIndex * perRow;
                                      final end = (start + perRow).clamp(
                                        0,
                                        _results.length,
                                      );
                                      return Padding(
                                        padding: EdgeInsets.only(bottom: gaps),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            for (
                                              var i = start;
                                              i < end;
                                              i++
                                            ) ...[
                                              if (i > start)
                                                SizedBox(width: gaps),
                                              SizedBox(
                                                width: cardWidth,
                                                height: cardHeight,
                                                child: PosterCard(
                                                  imageUrl:
                                                      _results[i].imageUrl,
                                                  title: _results[i].title,
                                                  subtitle:
                                                      _results[i]
                                                          .genres
                                                          .isNotEmpty
                                                      ? _results[i].genres.first
                                                      : null,
                                                  landscapeArtwork:
                                                      _results[i].source ==
                                                      ContentSource.shooflive,
                                                  landscapeFit:
                                                      _results[i].source ==
                                                          ContentSource
                                                              .shooflive
                                                      ? BoxFit.fill
                                                      : BoxFit.cover,
                                                  onTap: () {
                                                    Navigator.push(
                                                      context,
                                                      CupertinoPageRoute(
                                                        builder: (_) =>
                                                            ContentDetailsPage(
                                                              service: widget
                                                                  .service,
                                                              movie:
                                                                  _results[i],
                                                              profile:
                                                                  widget
                                                                      .profile ??
                                                                  widget
                                                                      .service
                                                                      .currentProfile,
                                                            ),
                                                      ),
                                                    );
                                                  },
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      );
                                    },
                                  );
                                },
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
    );
  }
}
