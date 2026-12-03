import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/widgets/app_tab_button.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/core/widgets/shared_movie_card.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';

class WatchHistoryPage extends StatefulWidget {
  final FaselService service;
  final UserProfile? profile;

  const WatchHistoryPage({super.key, required this.service, this.profile});

  @override
  State<WatchHistoryPage> createState() => _WatchHistoryPageState();
}

class _WatchHistoryPageState extends State<WatchHistoryPage> {
  int _selectedSegment = 0; // 0: movies, 1: tv
  List<Movie> _items = [];
  bool _isLoading = true;
  String? _errorMessage;
  int _loadId = 0;

  // In-memory cache per segment to avoid redundant re-fetches
  final Map<int, List<Movie>> _segmentCache = {};

  @override
  void initState() {
    super.initState();
    _loadContent();
  }

  Future<void> _loadContent({bool forceRefresh = false}) async {
    // Serve from cache if available and not forced
    if (!forceRefresh && _segmentCache.containsKey(_selectedSegment)) {
      setState(() {
        _items = _segmentCache[_selectedSegment]!;
        _isLoading = false;
        _errorMessage = null;
      });
      return;
    }

    final currentLoadId = ++_loadId;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final type = _selectedSegment == 0 ? 'movies' : 'tv';
      final fetched = await widget.service.fetchWatchHistory(type);
      // History is a content list: it must not replay the persisted position as
      // a timeline. Continue-watching is the screen that shows where playback
      // stopped.
      final items = fetched
          .map(
            (item) => Movie(
              title: item.title,
              imageUrl: item.imageUrl,
              contentUrl: item.contentUrl,
              dataTitle: item.dataTitle,
              dataEpisode: item.dataEpisode,
              dataType: item.dataType,
              dataSection: item.dataSection,
              dataAction: item.dataAction,
              dataPlayback: item.dataPlayback,
              genres: item.genres,
            ),
          )
          .toList();

      if (mounted && currentLoadId == _loadId) {
        _segmentCache[_selectedSegment] = items;
        setState(() {
          _items = items;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && currentLoadId == _loadId) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'حدث خطأ أثناء تحميل سجل المشاهدة';
        });
      }
    }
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

  Widget _buildItemCard(Movie item) {
    return SizedBox.expand(
      child: SharedMovieCard(
        movie: item,
        service: widget.service,
        profile: widget.profile,
        customWidth: double.infinity,
        onRemove: () {
          setState(() {
            _items.remove(item);
            _segmentCache[_selectedSegment] = List.from(_items);
          });
          if (mounted) {
            TopNotification.show(
              context,
              message: 'تم الحذف من سجل المشاهدة',
              type: NotificationType.success,
            );
          }
        },
      ),
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return const Expanded(child: Center(child: AppLoader(size: AppLoader.large)));
    }

    if (_errorMessage != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: Colors.red, size: 48),
            const SizedBox(height: 16),
            Text(_errorMessage!, style: const TextStyle(color: Colors.grey)),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => _loadContent(forceRefresh: true),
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

    if (_items.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              CupertinoIcons.time,
              color: Colors.white.withValues(alpha: 0.2),
              size: 80,
            ),
            const SizedBox(height: 20),
            const Text(
              'سجل المشاهدة فارغ',
              style: TextStyle(color: CupertinoColors.systemGrey, fontSize: 17),
            ),
          ],
        ),
      );
    }

    return GridView.builder(
      padding: EdgeInsets.fromLTRB(
        context.dp(16.0),
        context.dp(16.0),
        context.dp(16.0),
        context.dp(80.0),
      ),
      physics: const BouncingScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: AppSizes.posterColumns(context, horizontalPadding: context.dp(16.0), spacing: context.gridSpacing),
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
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          automaticallyImplyLeading: false,
          elevation: 0,
          centerTitle: true,
          title: const Text(
            'سجل المشاهدة',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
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
