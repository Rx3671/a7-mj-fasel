import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/widgets/app_tab_button.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';

import 'package:fasel_plus/features/details/details_page.dart';
import 'package:fasel_plus/core/widgets/responsive_widgets.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';

class ContentListPage extends StatefulWidget {
  final FaselService service;
  final String title;
  final String endpoint;
  final UserProfile? profile;

  const ContentListPage({
    super.key,
    required this.service,
    required this.title,
    required this.endpoint,
    this.profile,
  });

  @override
  State<ContentListPage> createState() => _ContentListPageState();
}

class _ContentListPageState extends State<ContentListPage> {
  List<Movie> _movies = [];
  bool _isLoading = true;
  String? _errorMessage;
  int _selectedSegment = 0; // 0: movies, 1: tv
  late String _currentEndpoint;

  @override
  void initState() {
    super.initState();
    _currentEndpoint = widget.endpoint;
    if (widget.endpoint == '/watched') {
      _currentEndpoint = '/watched?type=movies';
      _selectedSegment = 0;
    }
    _loadContent();
  }

  Future<void> _loadContent() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final movies = await widget.service.fetchGenericContentList(
        _currentEndpoint,
      );
      if (mounted) {
        setState(() {
          _movies = movies;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'حدث خطأ أثناء تحميل المحتوى';
        });
      }
    }
  }

  void _onSegmentChanged(int value) {
    if (value != _selectedSegment) {
      setState(() {
        _selectedSegment = value;
        _currentEndpoint = value == 0
            ? '/watched?type=movies'
            : '/watched?type=tv';
      });
      _loadContent();
    }
  }

  Widget _buildTabButton(String title, int index) => AppTabButton(
    label: title,
    isSelected: _selectedSegment == index,
    onTap: () => _onSegmentChanged(index),
  );

  Widget _buildContent() {
    if (_isLoading) {
      return const Center(child: AppLoader(size: AppLoader.large));
    }

    if (_errorMessage != null) {
      return Center(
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
              style: const TextStyle(
                color: CupertinoColors.systemGrey,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 24),
            CupertinoButton(
              color: const Color(0xFF2C2C2E),
              onPressed: _loadContent,
              child: const Text('إعادة المحاولة'),
            ),
          ],
        ),
      );
    }

    if (_movies.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              CupertinoIcons.film,
              color: Colors.white.withValues(alpha: 0.2),
              size: 80,
            ),
            const SizedBox(height: 20),
            const Text(
              'لا يوجد محتوى',
              style: TextStyle(color: CupertinoColors.systemGrey, fontSize: 17),
            ),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      child: Padding(
        padding: EdgeInsetsDirectional.only(
          top: context.dp(16.0),
          bottom: context.dp(80.0),
        ),
        child: PosterGridSection(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          items: _movies.map((movie) {
            Widget? removeButton;
            final isWatchedOrContinue =
                widget.endpoint.startsWith('/watched') ||
                widget.endpoint.startsWith('/continue-watching');
            if (isWatchedOrContinue) {
              removeButton = GestureDetector(
                onTap: () async {
                  final success = await widget.service.removeMovieFromHistory(
                    movie,
                  );
                  if (success) {
                    setState(() {
                      _movies.remove(movie);
                    });
                    if (mounted) {
                      TopNotification.show(
                        context,
                        message: 'تم الحذف بنجاح',
                        type: NotificationType.success,
                      );
                    }
                  } else if (mounted) {
                    TopNotification.show(
                      context,
                      message: 'حدث خطأ أثناء الإزالة',
                      type: NotificationType.error,
                    );
                  }
                },
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.6),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    CupertinoIcons.clear,
                    color: Colors.white,
                    size: 16,
                  ),
                ),
              );
            }

            return PosterGridItem(
              imageUrl: movie.imageUrl,
              title: movie.title,
              landscapeArtwork: movie.source == ContentSource.shooflive,
              subtitle: movie.genres.isNotEmpty ? movie.genres.first : null,
              resumePercentage: movie.resumePercentage,
              overlayButton: removeButton,
              onTap: () {
                Navigator.push(
                  context,
                  CupertinoPageRoute(
                    builder: (_) => ContentDetailsPage(
                      service: widget.service,
                      movie: movie,
                      profile: widget.profile ?? widget.service.currentProfile,
                    ),
                  ),
                );
              },
            );
          }).toList(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final showTabs =
        widget.endpoint == '/watched' ||
        widget.endpoint.startsWith('/watched?');

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          automaticallyImplyLeading: false,
          elevation: 0,
          centerTitle: true,
          title: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.title,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
              if (widget.endpoint == '/continue-watching') ...[
                const SizedBox(height: 2),
                const Text(
                  '(يُحفظ محليًا حتى الحذف اليدوي)',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.white54,
                    fontWeight: FontWeight.normal,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
              ],
            ],
          ),
          leading: const AppBackButton(),
        ),
        body: Column(
          children: [
            if (showTabs)
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _buildTabButton('الأفلام', 0),
                    const SizedBox(width: 16),
                    _buildTabButton('الحلقات', 1),
                  ],
                ),
              ),
            Expanded(child: _buildContent()),
          ],
        ),
      ),
    );
  }
}
