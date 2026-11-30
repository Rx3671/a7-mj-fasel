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
        backgroundColor: const Color(0xFF121212),
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(
            widget.person.realName,
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              color: Colors.white,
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
                    // Works Title
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(16, 16, 16, 12),
                        child: Text(
                          'أعماله/اعمالها:',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                    // Works Grid
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      sliver: _works.isEmpty
                          ? const SliverToBoxAdapter(
                              child: Center(
                                child: Padding(
                                  padding: EdgeInsets.all(32),
                                  child: Text(
                                    'لا توجد أعمال متاحة',
                                    style: TextStyle(
                                      color: Colors.white60,
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                              ),
                            )
                          : SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount:
                                        MediaQuery.of(context).size.width < 600
                                        ? 3
                                        : 5,
                                    childAspectRatio: AppSizes.posterAspectRatio,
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

  Widget _buildPersonHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Column(
        children: [
          // Person Image (Centered, Bigger)
          Container(
            width: 180,
            height: 180,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: Colors.grey[800],
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.4),
                  blurRadius: 12,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: widget.person.imageUrl.isNotEmpty
                ? AppCachedImage(
                    imageUrl: widget.person.imageUrl,
                    fit: BoxFit.cover,
                  )
                : const Icon(Icons.person, color: Colors.white24, size: 56),
          ),
          const SizedBox(height: 16),
          // Real Name (Yellow)
          Text(
            widget.person.realName,
            style: const TextStyle(
              color: Color(0xFFFFC107),
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          // Works count
          Text(
            '${_works.length} عمل',
            style: TextStyle(color: Colors.grey[400], fontSize: 13),
          ),
        ],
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
