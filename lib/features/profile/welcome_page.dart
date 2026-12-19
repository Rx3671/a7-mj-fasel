import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/core/theme/design_system.dart';

/// First-run visual introduction to MJ TV's main features.
class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  static const String seenKey = 'welcome_seen';

  static const List<String> featureImages = [
    'assets/images/welcome/welcome_01_intro.png',
    'assets/images/welcome/welcome_02_continue.png',
    'assets/images/welcome/welcome_03_features.png',
    'assets/images/welcome/welcome_04_backup.png',
    'assets/images/welcome/welcome_05_library.png',
    'assets/images/welcome/welcome_06_profile.png',
  ];

  static Future<bool> hasBeenSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(seenKey) ?? false;
    } catch (_) {
      // A broken preference store must not trap the person on this screen.
      return true;
    }
  }

  static Future<void> markSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(seenKey, true);
    } catch (_) {
      // Ignore: worst case the introduction shows once more.
    }
  }

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  late final PageController _pageController;
  int _currentPage = 0;
  bool _finishing = false;

  bool get _isLastPage => _currentPage == WelcomePage.featureImages.length - 1;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _nextPage() {
    if (_isLastPage) {
      _finish();
      return;
    }
    _pageController.nextPage(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _finish() async {
    if (_finishing) return;
    setState(() => _finishing = true);
    await WelcomePage.markSeen();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              PageView.builder(
                controller: _pageController,
                itemCount: WelcomePage.featureImages.length,
                onPageChanged: (page) => setState(() => _currentPage = page),
                itemBuilder: (context, index) => _WelcomeFeatureImage(
                  assetPath: WelcomePage.featureImages[index],
                ),
              ),
              Positioned(
                left: 20,
                right: 20,
                bottom: 18 + MediaQuery.paddingOf(context).bottom,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: _WelcomeControls(
                      currentPage: _currentPage,
                      pageCount: WelcomePage.featureImages.length,
                      isLastPage: _isLastPage,
                      finishing: _finishing,
                      onNext: _nextPage,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WelcomeFeatureImage extends StatelessWidget {
  const _WelcomeFeatureImage({required this.assetPath});

  final String assetPath;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: AspectRatio(
            // Fill a widescreen frame so portrait/square-ish slide artwork
            // does not appear as a small inset image on the welcome screen.
            aspectRatio: 16 / 9,
            child: Image.asset(
              assetPath,
              width: double.infinity,
              height: double.infinity,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.high,
              errorBuilder: (context, error, stackTrace) => const Center(
                child: Icon(
                  CupertinoIcons.photo,
                  color: AppColors.textSecondary,
                  size: 42,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WelcomeControls extends StatelessWidget {
  const _WelcomeControls({
    required this.currentPage,
    required this.pageCount,
    required this.isLastPage,
    required this.finishing,
    required this.onNext,
  });

  final int currentPage;
  final int pageCount;
  final bool isLastPage;
  final bool finishing;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(
            pageCount,
            (index) => AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              margin: const EdgeInsets.symmetric(horizontal: 4),
              width: index == currentPage ? 24 : 7,
              height: 7,
              decoration: BoxDecoration(
                color: index == currentPage
                    ? AppColors.primary
                    : Colors.white38,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: finishing ? null : onNext,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.black,
              disabledBackgroundColor: AppColors.primary.withValues(alpha: 0.5),
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Text(
              isLastPage ? 'تخطي' : 'التالي',
              style: const TextStyle(
                fontFamily: 'ThmanyahSans',
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '${currentPage + 1} / $pageCount',
          style: const TextStyle(
            color: Colors.white70,
            fontFamily: 'ThmanyahSans',
            fontSize: 12,
          ),
        ),
      ],
    );
  }
}
