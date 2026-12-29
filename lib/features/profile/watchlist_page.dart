import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/widgets/app_tab_button.dart';
import 'package:fasel_plus/features/details/details_page.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';

class WatchlistPage extends StatefulWidget {
  final FaselService service;
  final bool embedded;
  final UserProfile? profile;

  const WatchlistPage({
    super.key,
    required this.service,
    this.embedded = false,
    this.profile,
  });

  @override
  State<WatchlistPage> createState() => _WatchlistPageState();
}

class _WatchlistPageState extends State<WatchlistPage> {
  int _selectedSegment = 0; // 0: movies, 1: series
  List<Movie> _items = [];
  bool _isLoading = true;
  String? _errorMessage;

  // In-memory cache per segment to avoid redundant re-fetches
  final Map<int, List<Movie>> _segmentCache = {};

  @override
  void initState() {
    super.initState();
    _loadContent();
  }

  /// Loads "my list" from the local store.
  ///
  /// The list is local on purpose: it holds what this device saved (poster path
  /// plus the series/movie link) and never touches the transport account's own
  /// favourites, so a save survives offline and no account data is shown.
  Future<void> _loadContent({bool forceRefresh = false}) async {
    if (!forceRefresh && _segmentCache.containsKey(_selectedSegment)) {
      setState(() {
        _items = _segmentCache[_selectedSegment]!;
        _isLoading = false;
        _errorMessage = null;
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final all = await WatchlistStore.all();
      final items = all
          .where((m) => _isMovieEntry(m) == (_selectedSegment == 0))
          .toList();
      if (!mounted) return;
      _segmentCache[_selectedSegment] = items;
      setState(() {
        _items = items;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'حدث خطأ أثناء تحميل القائمة';
      });
    }
  }

  /// Entries without a known type fall into the films tab, which is where an
  /// untyped save most often comes from.
  static bool _isMovieEntry(Movie movie) {
    final type = (movie.dataType ?? '').toLowerCase();
    final section = (movie.dataSection ?? '').toLowerCase();
    final isSeries =
        type.contains('series') ||
        type.contains('tv') ||
        type.contains('anime') ||
        section.contains('series') ||
        section.contains('tv') ||
        section.contains('anime');
    return !isSeries;
  }

  void _onSegmentChanged(int value) {
    if (value != _selectedSegment) {
      setState(() {
        _selectedSegment = value;
      });
      _loadContent();
    }
  }

  Widget _buildTabButton(String title, int index) => AppTabButton(
    label: title,
    isSelected: _selectedSegment == index,
    onTap: () => _onSegmentChanged(index),
  );

  Widget _buildItemCard(Movie movie) {
    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          ContentDetailsPage.prefetchRoute(
            service: widget.service,
            movie: movie,
            profile: widget.profile ?? widget.service.currentProfile,
          ),
        );
      },
      child: Stack(
        children: [
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: AppColors.border.withValues(alpha: 0.72),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 12,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: ColoredBox(
                color: AppColors.surface,
                child: AppCachedImage(
                  imageUrl: movie.imageUrl,
                  fit: BoxFit.contain,
                  width: double.infinity,
                  height: double.infinity,
                ),
              ),
            ),
          ),
          // Delete Button
          Positioned(
            top: 6,
            right: 6,
            child: GestureDetector(
              onTap: () async {
                // Keyed by the saved link, which is the store's identity.
                await WatchlistStore.remove(movie.contentUrl);
                if (!mounted) return;
                setState(() {
                  _items.remove(movie);
                  _segmentCache[_selectedSegment] = List.from(_items);
                });
                if (context.mounted) {
                  TopNotification.show(
                    context,
                    message: 'تم الحذف من القائمة',
                    type: NotificationType.success,
                  );
                }
              },
              child: Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: AppColors.background.withValues(alpha: 0.86),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                ),
                child: const Icon(Icons.close, color: Colors.white, size: 14),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return const Center(child: AppLoader());
    }

    if (_errorMessage != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.error_outline,
              color: AppColors.accent.withValues(alpha: 0.8),
              size: 44,
            ),
            const SizedBox(height: 16),
            Text(
              _errorMessage!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontFamily: 'ThmanyahSans',
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _loadContent,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.background,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text(
                'إعادة المحاولة',
                style: TextStyle(fontFamily: 'ThmanyahSans'),
              ),
            ),
          ],
        ),
      );
    }

    if (_items.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              CupertinoIcons.bookmark,
              color: Colors.white.withValues(alpha: 0.2),
              size: 80,
            ),
            const SizedBox(height: 20),
            const Text(
              'القائمة فارغة',
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 16,
                fontFamily: 'ThmanyahSans',
              ),
            ),
          ],
        ),
      );
    }

    return GridView.builder(
      padding: EdgeInsets.fromLTRB(
        context.dp(16.0),
        widget.embedded ? context.dp(20.0) : context.dp(16.0),
        context.dp(16.0),
        context.dp(80.0),
      ),
      physics: const BouncingScrollPhysics(),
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
      itemCount: _items.length,
      itemBuilder: (context, index) => _buildItemCard(_items[index]),
    );
  }

  @override
  Widget build(BuildContext context) {
    // If embedded in home page, don't show scaffold
    if (widget.embedded) {
      return Directionality(
        textDirection: TextDirection.rtl,
        child: Column(
          children: [
            // Fixed tab bar at top
            Container(
              padding: EdgeInsets.fromLTRB(
                context.dp(16.0),
                MediaQuery.of(context).size.width >= 600
                    ? context.dp(115.0)
                    : context.dp(
                        155.0,
                      ), // Responsive, DPI-scaled top spacing to prevent header overlaps
                context.dp(16.0),
                context.dp(4.0),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.start, // Align right (RTL)
                children: [
                  _buildTabButton('الأفلام', 0),
                  const SizedBox(width: 16),
                  _buildTabButton('المسلسلات', 1),
                ],
              ),
            ),
            // Scrollable content below
            Expanded(child: _buildContent()),
          ],
        ),
      );
    }

    // Standalone page with Scaffold
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          surfaceTintColor: Colors.transparent,
          foregroundColor: AppColors.textPrimary,
          automaticallyImplyLeading: false,
          elevation: 0,
          centerTitle: true,
          title: const Text(
            'قائمتي',
            style: TextStyle(
              fontFamily: 'ThmanyahSans',
              fontWeight: FontWeight.bold,
              fontSize: 20,
            ),
          ),
          leading: const AppBackButton(),
        ),
        body: Column(
          children: [
            // Tabs just above posters
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _buildTabButton('الأفلام', 0),
                  const SizedBox(width: 16),
                  _buildTabButton('المسلسلات', 1),
                ],
              ),
            ),
            // Scrollable content
            Expanded(child: _buildContent()),
          ],
        ),
      ),
    );
  }
}
