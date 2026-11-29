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

  /// Monotonic id so a slow earlier response can never overwrite a newer one.
  int _requestId = 0;

  /// Repeated terms (backspace then retype) are served from memory, no request.
  final Map<String, List<Movie>> _cache = {};

  /// Pagination. The API takes `page`, and one page is too thin a result set —
  /// the first two pages are fetched up front, then more as the list is scrolled.
  int _page = 0;
  double _lastLoadOffset = 0;
  bool _isLoadingMore = false;
  bool _hasMore = true;

  /// Pages fetched automatically for each new query.
  static const int _autoPages = 1;

  /// Hard ceiling on pages. The API answers {response: failure, status: 409}`n  /// once a client asks for too many, so we stop well before that instead of
  /// letting a scroll gesture hammer the server into an error.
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

  Future<void> _doSearch() async {
    final query = _controller.text.trim();
    if (query.isEmpty) return;
    _focusNode.unfocus();

    final cached = _cache[query.toLowerCase()];
    if (cached != null) {
      setState(() {
        _results = List.of(cached);
        _isLoading = false;
        _hasSearched = true;
        _page = _autoPages;
        _hasMore = true;
      });
      return;
    }

    final id = ++_requestId;
    setState(() {
      _isLoading = true;
      _hasSearched = true;
      _results = [];
      _page = 0;
      _hasMore = true;
      _lastLoadOffset = 0;
    });

    final first = await widget.service.search(query, page: 1);
    if (!mounted || id != _requestId) return;
    setState(() {
      _results = first;
      _isLoading = false;
      _page = 1;
    });

    // Fill the screen: page 2 arrives without the user asking for it.
    while (mounted && id == _requestId && _page < _autoPages && _hasMore) {
      await _loadMore();
    }

    if (_results.isNotEmpty) {
      _cache[query.toLowerCase()] = List.of(_results);
      if (_cache.length > 20) {
        _cache.remove(_cache.keys.first);
      }
    }
  }

  /// Appends the next page. De-duplicated, since pages can overlap.
  Future<bool> _loadMore() async {
    if (_isLoadingMore || !_hasMore) return false;
    if (_page >= _maxPages) {
      setState(() => _hasMore = false);
      return false;
    }
    final query = _controller.text.trim();
    if (query.isEmpty) return false;

    final id = _requestId;
    setState(() => _isLoadingMore = true);

    final nextPage = _page + 1;
    final more = await widget.service.search(query, page: nextPage);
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
  }

  void _clearSearch() {
    _requestId++;
    _controller.clear();
    setState(() {
      _results = [];
      _hasSearched = false;
      _isLoading = false;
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
                                _hasSearched
                                    ? 'لا توجد نتائج بحث لـ "${_controller.text}"'
                                    : 'ابحث عن الأفلام والمسلسلات المفضلة لديك',
                                style: const TextStyle(
                                  color: CupertinoColors.systemGrey,
                                  fontSize: 17,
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
                              child: Text(
                                'نتائج البحث (${_results.length})',
                                style: const TextStyle(
                                  color: CupertinoColors.systemGrey,
                                  fontSize: 14,
                                ),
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
                                      final cardWidth =
                                          AppSizes.posterWidth(context);
                                      final cardHeight =
                                          AppSizes.posterHeight(context);
                                      final gaps = context.dp(7.0);
                                      final perRow =
                                          AppSizes.posterPerRow(context);
                                      final rowCount =
                                          (_results.length + perRow - 1) ~/
                                              perRow;
                                      return ListView.builder(
                                        shrinkWrap: true,
                                        physics:
                                            const NeverScrollableScrollPhysics(),
                                        itemCount:
                                            rowCount +
                                            (_isLoadingMore ? 1 : 0),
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
                                            padding:
                                                EdgeInsets.only(bottom: gaps),
                                            child: Row(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                for (var i = start;
                                                    i < end;
                                                    i++) ...[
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
                                                              ? _results[i]
                                                                    .genres
                                                                    .first
                                                              : null,
                                                      showTitle: true,
                                                      onTap: () {
                                                        Navigator.push(
                                                          context,
                                                          CupertinoPageRoute(
                                                            builder: (_) =>
                                                                ContentDetailsPage(
                                                              service:
                                                                  widget.service,
                                                              movie:
                                                                  _results[i],
                                                              profile: widget
                                                                      .profile ??
                                                                  widget.service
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
