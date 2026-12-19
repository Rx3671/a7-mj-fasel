import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/widgets/shared_movie_card.dart';
import 'package:fasel_plus/services/services.dart';

/// Standalone Shooflive Turkish-subtitled catalogue, styled like the app's
/// existing dark series listing pages.
class TurkishSeriesPage extends StatefulWidget {
  const TurkishSeriesPage({
    super.key,
    required this.service,
    this.profile,
    this.fetchSeries,
  });

  final FaselService service;
  final UserProfile? profile;

  /// Optional catalogue loader, allowing this screen's states to be tested
  /// without issuing requests to a live third-party site.
  final Future<List<Movie>> Function({int page})? fetchSeries;

  @override
  State<TurkishSeriesPage> createState() => _TurkishSeriesPageState();
}

class _TurkishSeriesPageState extends State<TurkishSeriesPage> {
  final List<Movie> _series = <Movie>[];
  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPage(reset: true);
  }

  Future<void> _loadPage({bool reset = false}) async {
    if (_loadingMore || (!reset && !_hasMore)) return;
    setState(() {
      _error = null;
      if (reset) {
        _loading = true;
        _page = 1;
        _series.clear();
      } else {
        _loadingMore = true;
      }
    });

    try {
      final nextPage = reset ? 1 : _page + 1;
      final items =
          await (widget.fetchSeries ?? widget.service.fetchTurkishSeries)(
            page: nextPage,
          );
      if (!mounted) return;
      setState(() {
        _series.addAll(items);
        _page = nextPage;
        _hasMore = items.isNotEmpty;
        _loading = false;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = 'تعذّر تحميل المسلسلات التركية المترجمة.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        automaticallyImplyLeading: false,
        flexibleSpace: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
            child: Container(color: Colors.black.withValues(alpha: 0.45)),
          ),
        ),
        elevation: 0,
        leading: const AppBackButton(),
        title: const Text(
          'مسلسلات تركية مترجمة',
          style: TextStyle(fontFamily: 'ThmanyahSans', fontSize: 17),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        bottom: false,
        child: _loading
            ? const Center(child: AppLoader())
            : _error != null && _series.isEmpty
            ? _messageState(
                icon: CupertinoIcons.wifi_exclamationmark,
                message: _error!,
                actionLabel: 'إعادة المحاولة',
                onAction: () => _loadPage(reset: true),
              )
            : _series.isEmpty
            ? _messageState(
                icon: CupertinoIcons.tv,
                message: 'لا توجد مسلسلات تركية مترجمة للعرض حاليًا.',
                actionLabel: 'إعادة المحاولة',
                onAction: () => _loadPage(reset: true),
              )
            : RefreshIndicator(
                color: Colors.white,
                backgroundColor: const Color(0xFF1E1E24),
                onRefresh: () => _loadPage(reset: true),
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        context.dp(20),
                        context.dp(16),
                        context.dp(20),
                        12,
                      ),
                      sliver: SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: AppSizes.posterColumns(context),
                          childAspectRatio: AppSizes.posterAspectRatio,
                          crossAxisSpacing: context.gridSpacing,
                          mainAxisSpacing: context.gridSpacing,
                        ),
                        itemCount: _series.length,
                        itemBuilder: (context, index) => SharedMovieCard(
                          movie: _series[index],
                          service: widget.service,
                          profile: widget.profile,
                          showTitleOverlay: true,
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 96, top: 12),
                        child: Center(
                          child: _loadingMore
                              ? const AppLoader()
                              : _error != null
                              ? CupertinoButton(
                                  onPressed: () => _loadPage(),
                                  child: const Text(
                                    'تعذّر تحميل المزيد — أعد المحاولة',
                                  ),
                                )
                              : _hasMore
                              ? CupertinoButton(
                                  color: const Color(0xFF242429),
                                  onPressed: () => _loadPage(),
                                  child: const Text('تحميل المزيد'),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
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
              child: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}
