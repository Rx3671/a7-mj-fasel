import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/widgets/shared_movie_card.dart';
import 'package:fasel_plus/core/widgets/responsive_widgets.dart';
import 'package:fasel_plus/services/services.dart';

/// Standalone Shooflive series catalogue, styled like the app's existing dark
/// listing pages. Each category archive is fetched lazily as its home section
/// enters view, and its grid loads more pages as the user scrolls.
class ShoofliveSeriesPage extends StatefulWidget {
  const ShoofliveSeriesPage({
    super.key,
    required this.service,
    this.profile,
    this.initialCategory = ShoofliveSeriesCategory.turkish,
    this.fetchSeries,
    this.fetchSeriesForCategory,
  });

  final FaselService service;
  final UserProfile? profile;
  final ShoofliveSeriesCategory initialCategory;

  /// Legacy/test loader used by the translated-Turkish listing.
  final Future<List<Movie>> Function({int page})? fetchSeries;

  /// Optional category-aware loader for isolated page tests.
  final Future<List<Movie>> Function({
    required ShoofliveSeriesCategory category,
    required int page,
  })?
  fetchSeriesForCategory;

  @override
  State<ShoofliveSeriesPage> createState() => _ShoofliveSeriesPageState();
}

/// Keeps the existing public screen name and one-category behaviour intact.
class TurkishSeriesPage extends ShoofliveSeriesPage {
  const TurkishSeriesPage({
    super.key,
    required super.service,
    super.profile,
    super.fetchSeries,
  });
}

class _ShoofliveSeriesPageState extends State<ShoofliveSeriesPage> {
  final List<Movie> _series = <Movie>[];
  late ShoofliveSeriesCategory _category;
  int _loadId = 0;
  int _page = 0;
  bool _fetching = false;
  bool _loading = true;
  bool _hasMore = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _category = widget.initialCategory;
    _loadPage(reset: true);
  }

  Future<void> _loadPage({bool reset = false}) async {
    if (_fetching || (!reset && !_hasMore)) return;
    _fetching = true;
    final requestId = ++_loadId;
    final requestedCategory = _category;
    final nextPage = reset ? 1 : _page + 1;
    setState(() {
      _error = null;
      // The full-screen skeleton only appears when there is nothing to show.
      if (_series.isEmpty) _loading = true;
    });

    try {
      final items = widget.fetchSeries != null
          ? await widget.fetchSeries!(page: nextPage)
          : widget.fetchSeriesForCategory != null
          ? await widget.fetchSeriesForCategory!(
              category: requestedCategory,
              page: nextPage,
            )
          : await widget.service.fetchSeriesCategory(
              requestedCategory,
              page: nextPage,
            );
      if (!mounted || requestId != _loadId) return;
      setState(() {
        // Old posters stay on screen until the refreshed ones arrive.
        if (reset) _series.clear();
        final seen = _series.map((movie) => movie.contentUrl).toSet();
        final newItems = items
            .where((movie) => seen.add(movie.contentUrl))
            .toList(growable: false);
        _series.addAll(newItems);
        _page = nextPage;
        _hasMore = items.isNotEmpty && newItems.isNotEmpty;
      });
    } catch (_) {
      if (!mounted || requestId != _loadId) return;
      if (reset && _series.isNotEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('تعذّر تحديث القائمة.')));
      } else {
        setState(() => _error = _errorMessage);
      }
    } finally {
      if (mounted && requestId == _loadId) {
        _fetching = false;
        setState(() => _loading = false);
      }
    }
  }

  String get _errorMessage => _category == ShoofliveSeriesCategory.turkish
      ? 'تعذّر تحميل المسلسلات التركية المترجمة.'
      : 'تعذّر تحميل مسلسلات ${_category.label}.';

  /// Called while the grid builds a poster from the last row.
  void _scheduleNextPage() {
    if (_fetching || !_hasMore || _error != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _error == null) _loadPage();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: false,
      appBar: AppBar(
        backgroundColor: Colors.black,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        automaticallyImplyLeading: false,
        leading: const AppBackButton(),
        title: Text(
          'مسلسلات ${_category.label}',
          style: const TextStyle(
            fontFamily: 'ThmanyahSans',
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
        centerTitle: true,
      ),
      // The grid starts below the opaque app bar and respects remaining insets.
      body: Builder(builder: _buildBody),
    );
  }

  String get _emptyMessage => _category == ShoofliveSeriesCategory.turkish
      ? 'لا توجد مسلسلات تركية مترجمة للعرض حاليًا.'
      : 'لا توجد مسلسلات ${_category.label} للعرض حاليًا.';

  Widget _buildBody(BuildContext context) {
    final insets = MediaQuery.paddingOf(context);
    final side = context.dp(12);
    final spacing = context.gridSpacing;
    final width =
        MediaQuery.sizeOf(context).width - insets.horizontal - side * 2;
    final columns =
        ((width + spacing) /
                (AppSizes.rowPosterWidth(context) * 1.25 + spacing))
            .floor()
            .clamp(2, 12);
    final grid = SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      childAspectRatio: PosterCard.landscapeAspectRatio,
      crossAxisSpacing: spacing,
      mainAxisSpacing: spacing,
    );
    final padding = EdgeInsets.fromLTRB(
      insets.left + side,
      insets.top + 12,
      insets.right + side,
      12,
    );

    if (_series.isEmpty) {
      if (_loading) {
        return _SkeletonGrid(delegate: grid, padding: padding);
      }
      return _messageState(
        icon: _error != null
            ? CupertinoIcons.wifi_exclamationmark
            : CupertinoIcons.tv,
        message: _error ?? _emptyMessage,
        actionLabel: 'إعادة المحاولة',
        onAction: () => _loadPage(reset: true),
      );
    }

    return RefreshIndicator(
      edgeOffset: insets.top,
      color: Colors.white,
      backgroundColor: const Color(0xFF1E1E24),
      onRefresh: () {
        widget.service.invalidateSeriesCategoryCache(category: _category);
        return _loadPage(reset: true);
      },
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          SliverPadding(
            padding: padding,
            sliver: SliverGrid.builder(
              gridDelegate: grid,
              itemCount: _series.length,
              itemBuilder: (context, index) {
                if (index >= _series.length - columns) _scheduleNextPage();
                return SharedMovieCard(
                  movie: _series[index],
                  service: widget.service,
                  profile: widget.profile,
                  showTitleOverlay: true,
                );
              },
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: 8, bottom: insets.bottom + 72),
              child: Center(child: _footer()),
            ),
          ),
        ],
      ),
    );
  }

  Widget _footer() {
    if (_error != null) {
      return CupertinoButton(
        color: const Color(0xFF242429),
        borderRadius: BorderRadius.circular(24),
        onPressed: () => _loadPage(),
        child: const Text(
          'تعذّر تحميل المزيد — أعد المحاولة',
          style: TextStyle(
            color: Colors.white,
            fontFamily: 'ThmanyahSans',
            fontSize: 14,
          ),
        ),
      );
    }
    if (_hasMore) return const AppLoader();
    return const Text(
      'وصلت إلى نهاية القائمة',
      style: TextStyle(
        color: Colors.white38,
        fontFamily: 'ThmanyahSans',
        fontSize: 13,
      ),
    );
  }

  Widget _messageState({
    required IconData icon,
    required String message,
    required String actionLabel,
    required VoidCallback onAction,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: Colors.white38),
            const SizedBox(height: 14),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontFamily: 'ThmanyahSans',
              ),
            ),
            const SizedBox(height: 16),
            CupertinoButton(
              color: const Color(0xFF242429),
              onPressed: onAction,
              child: Text(
                actionLabel,
                style: const TextStyle(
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
}

/// Pulsing poster placeholders shown during the first load.
class _SkeletonGrid extends StatefulWidget {
  const _SkeletonGrid({required this.delegate, required this.padding});

  final SliverGridDelegate delegate;
  final EdgeInsets padding;

  @override
  State<_SkeletonGrid> createState() => _SkeletonGridState();
}

class _SkeletonGridState extends State<_SkeletonGrid>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
    lowerBound: 0.4,
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _pulse,
      child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: widget.padding,
        gridDelegate: widget.delegate,
        itemCount: 24,
        itemBuilder: (_, _) => DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFF1E1E24),
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
    );
  }
}
