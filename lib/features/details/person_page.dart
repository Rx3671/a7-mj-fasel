import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/features/details/details_page.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';

/// Page to display a person's filmography
class PersonPage extends StatefulWidget {
  final FaselService service;
  final CastMember person;
  final UserProfile? profile;

  const PersonPage({
    super.key,
    required this.service,
    required this.person,
    this.profile,
  });

  @override
  State<PersonPage> createState() => _PersonPageState();
}

class _PersonPageState extends State<PersonPage> {
  List<Movie> _works = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  int _currentPage = 1;
  bool _hasMore = true;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _loadWorks();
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
      _loadWorks(loadMore: true);
    }
  }

  String? _extractPersonId() {
    final url = widget.person.profileUrl;
    if (url == null) return null;
    final uri = Uri.tryParse(url);
    if (uri != null && uri.pathSegments.isNotEmpty) {
      // /person/67688 -> 67688
      final lastSegment = uri.pathSegments.last;
      if (RegExp(r'^\d+$').hasMatch(lastSegment)) {
        return lastSegment;
      }
    }
    return null;
  }

  Future<void> _loadWorks({bool loadMore = false}) async {
    final personId = _extractPersonId();
    if (personId == null) {
      setState(() => _isLoading = false);
      return;
    }

    if (loadMore) {
      if (_isLoadingMore || !_hasMore) return;
      setState(() => _isLoadingMore = true);
    } else {
      setState(() {
        _isLoading = true;
        _works = [];
        _currentPage = 1;
        _hasMore = true;
      });
    }

    try {
      final newWorks = await widget.service.fetchPersonWorks(
        personId: personId,
        page: _currentPage,
      );

      if (mounted) {
        setState(() {
          if (newWorks.isEmpty) {
            _hasMore = false;
          } else {
            _works.addAll(newWorks);
            _currentPage++;
          }
        });
      }
    } catch (e) {
      debugPrint('Error loading person works: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isLoadingMore = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: const Text(
            'الملف الفني',
            style: TextStyle(
              fontFamily: 'ThmanyahSans',
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
              fontSize: 16,
            ),
          ),
          centerTitle: true,
          backgroundColor: Colors.transparent,
          flexibleSpace: ClipRRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
              child: Container(color: Colors.black.withValues(alpha: 0.5)),
            ),
          ),
          elevation: 0,
          leading: const AppBackButton(),
        ),
        body: SafeArea(
          child: _isLoading
              ? const Center(child: AppLoader())
              : CustomScrollView(
                  controller: _scrollController,
                  physics: const BouncingScrollPhysics(),
                  slivers: [
                    // Person Header
                    SliverToBoxAdapter(child: _buildPersonHeader()),
                    // Filmography heading and result count
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
                        child: Row(
                          children: [
                            const Text(
                              'الأعمال',
                              style: TextStyle(
                                color: AppColors.textPrimary,
                                fontFamily: 'ThmanyahSans',
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceElevated,
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                '${_works.length}',
                                style: const TextStyle(
                                  color: AppColors.primary,
                                  fontFamily: 'ThmanyahSans',
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const Spacer(),
                            if (_works.isNotEmpty)
                              const Icon(
                                CupertinoIcons.film,
                                color: AppColors.textMuted,
                                size: 18,
                              ),
                          ],
                        ),
                      ),
                    ),
                    // Works Grid or a retryable empty state
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      sliver: _works.isEmpty
                          ? SliverToBoxAdapter(child: _buildEmptyState())
                          : SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount:
                                        MediaQuery.of(context).size.width < 600
                                        ? 3
                                        : 5,
                                    childAspectRatio:
                                        AppSizes.posterAspectRatio,
                                    crossAxisSpacing: 10,
                                    mainAxisSpacing: 10,
                                  ),
                              delegate: SliverChildBuilderDelegate(
                                (context, index) {
                                  if (index >= _works.length) {
                                    return const Center(
                                      child: AppLoader(size: AppLoader.medium),
                                    );
                                  }
                                  return _buildWorkCard(_works[index]);
                                },
                                childCount:
                                    _works.length + (_isLoadingMore ? 1 : 0),
                              ),
                            ),
                    ),
                    // Bottom padding
                    const SliverToBoxAdapter(child: SizedBox(height: 32)),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 48),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          children: [
            const Icon(CupertinoIcons.film, color: AppColors.primary, size: 30),
            const SizedBox(height: 12),
            const Text(
              'لم تظهر الأعمال بعد',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontFamily: 'ThmanyahSans',
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'أعد المحاولة لجلب قائمة الأفلام والمسلسلات.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textSecondary,
                fontFamily: 'ThmanyahSans',
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: _isLoading ? null : () => _loadWorks(),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
              ),
              icon: const Icon(CupertinoIcons.arrow_clockwise, size: 16),
              label: const Text(
                'إعادة المحاولة',
                style: TextStyle(
                  fontFamily: 'ThmanyahSans',
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPersonHeader() {
    final compact = MediaQuery.of(context).size.width < 600;
    final portraitSize = compact ? 116.0 : 142.0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(18, 24, 18, 20),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [AppColors.surfaceElevated, AppColors.surface],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          children: [
            Container(
              width: portraitSize,
              height: portraitSize,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.62),
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.12),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: widget.person.imageUrl.isNotEmpty
                  ? AppCachedImage(
                      imageUrl: widget.person.imageUrl,
                      fit: BoxFit.cover,
                      width: portraitSize,
                      height: portraitSize,
                    )
                  : const Icon(
                      CupertinoIcons.person_crop_square,
                      color: AppColors.textMuted,
                      size: 52,
                    ),
            ),
            const SizedBox(height: 18),
            Text(
              widget.person.realName,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontFamily: 'ThmanyahSans',
                fontSize: 24,
                fontWeight: FontWeight.w800,
              ),
            ),
            if (widget.person.characterName.trim().isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                widget.person.characterName,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontFamily: 'ThmanyahSans',
                  fontSize: 13,
                ),
              ),
            ],
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.background.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    CupertinoIcons.film,
                    color: AppColors.primary,
                    size: 14,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    '${_works.length} عمل',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontFamily: 'ThmanyahSans',
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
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

  Widget _buildWorkCard(Movie movie) {
    return GestureDetector(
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
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: Colors.grey[900],
        ),
        clipBehavior: Clip.antiAlias,
        child: AppCachedImage(imageUrl: movie.imageUrl, fit: BoxFit.cover),
      ),
    );
  }
}
