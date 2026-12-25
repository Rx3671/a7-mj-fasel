import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/features/home/home_page.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';

class ProfilesPage extends StatefulWidget {
  final FaselService service;
  final bool showBackButton;
  final String? currentProfileUuid;

  const ProfilesPage({
    super.key,
    required this.service,
    this.showBackButton = false,
    this.currentProfileUuid,
  });

  @override
  State<ProfilesPage> createState() => _ProfilesPageState();
}

class _ProfilesPageState extends State<ProfilesPage>
    with SingleTickerProviderStateMixin {
  List<UserProfile> _profiles = [];
  bool _isLoading = true;
  late AnimationController _animationController;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeOut),
    );
    _loadProfiles();
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  void _loadProfiles() async {
    final profiles = await widget.service.fetchProfiles();
    if (mounted) {
      setState(() {
        _profiles = profiles;
        _isLoading = false;
      });
      _animationController.forward();
    }
  }

  void _selectProfile(UserProfile profile) async {
    // Show selection animation
    showCupertinoDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Center(
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: const Color(0xFF2C2C2E),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const AppLoader(),
              const SizedBox(height: 16),
              Text(
                'مرحباً ${profile.name}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    await widget.service.selectProfile(profile.uuid);

    if (!mounted) return;
    Navigator.pop(context); // Close loading

    // Clear all pages and go to HomePage
    Navigator.pushAndRemoveUntil(
      context,
      CupertinoPageRoute(
        builder: (_) => HomePage(service: widget.service, profile: profile),
      ),
      (route) => false, // Remove all routes
    );
  }

  Widget _buildNoProfilesState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            CupertinoIcons.profile_circled,
            size: 80,
            color: Colors.white.withValues(alpha: 0.2),
          ),
          const SizedBox(height: 24),
          const Text(
            'لا توجد ملفات شخصية لهذا الحساب',
            style: TextStyle(color: Colors.white, fontSize: 18),
          ),
          const SizedBox(height: 32),
          ElevatedButton(
            onPressed: () {
              setState(() => _isLoading = true);
              _loadProfiles();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: Colors.black,
              shape: const StadiumBorder(),
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            ),
            child: const Text(
              'إعادة المحاولة',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontFamily: 'ThmanyahSans',
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                // Back button row
                if (widget.showBackButton)
                  Padding(
                    padding: const EdgeInsets.only(right: 16, top: 12),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: const AppBackButton(),
                    ),
                  )
                else
                  const SizedBox(height: 40),
                // Title
                Text(
                  'من يشاهد؟',
                  style: TextStyle(
                    fontSize: AppSizes.responsiveValue(context, 24, 28, 32),
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'اختر ملفك الشخصي',
                  style: TextStyle(
                    fontSize: AppSizes.responsiveValue(context, 13, 15, 17),
                    color: Colors.white.withValues(alpha: 0.5),
                  ),
                ),
                SizedBox(
                  height:
                      MediaQuery.of(context).orientation ==
                          Orientation.landscape
                      ? 12.0
                      : AppSizes.responsiveValue(context, 24, 36, 44),
                ),

                // Profiles Grid
                Expanded(
                  child: _isLoading
                      ? const SizedBox.shrink()
                      : _profiles.isEmpty
                      ? _buildNoProfilesState()
                      : FadeTransition(
                          opacity: _fadeAnimation,
                          child: Align(
                            alignment: Alignment.topCenter,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 700),
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: AppSizes.responsiveValue(
                                    context,
                                    24,
                                    40,
                                    56,
                                  ),
                                  vertical:
                                      MediaQuery.of(context).orientation ==
                                          Orientation.landscape
                                      ? 8.0
                                      : 20.0,
                                ),
                                child: SingleChildScrollView(
                                  child: Wrap(
                                    spacing:
                                        MediaQuery.of(context).orientation ==
                                            Orientation.landscape
                                        ? 16.0
                                        : AppSizes.responsiveValue(
                                            context,
                                            20,
                                            28,
                                            36,
                                          ),
                                    runSpacing:
                                        MediaQuery.of(context).orientation ==
                                            Orientation.landscape
                                        ? 16.0
                                        : AppSizes.responsiveValue(
                                            context,
                                            24,
                                            30,
                                            36,
                                          ),
                                    alignment: WrapAlignment.center,
                                    children: _profiles.map((profile) {
                                      return _buildProfileCard(profile);
                                    }).toList(),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
              ],
            ),
            if (_isLoading) const Center(child: AppLoader()),
          ],
        ),
      ),
    );
  }

  Widget _buildProfileCard(UserProfile profile) {
    final bool isCurrentProfile = widget.currentProfileUuid == profile.uuid;
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final avatarSize = isLandscape
        ? 76.0
        : AppSizes.responsiveValue(context, 82, 105, 125);

    return GestureDetector(
      onTap: () => _selectProfile(profile),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Avatar with premium dynamic pink and blue gradient border
          AnimatedGradientBorder(
            size: avatarSize,
            borderRadius: (isLandscape ? 12.0 : 16.0),
            borderWidth: isCurrentProfile ? 2.5 : 1.5,
            animate: isCurrentProfile,
            child: AppCachedImage(
              imageUrl: profile.avatarUrl,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
            ),
          ),
          SizedBox(height: isLandscape ? 6.0 : 10.0),
          Text(
            profile.name,
            style: TextStyle(
              fontSize: isLandscape
                  ? 11.5
                  : AppSizes.responsiveValue(context, 13.5, 15.5, 17.5),
              color: CupertinoColors.systemGrey,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.5,
              fontFamily: 'ThmanyahSans',
            ),
          ),
        ],
      ),
    );
  }
}

class AnimatedGradientBorder extends StatefulWidget {
  final Widget child;
  final double size;
  final double borderWidth;
  final double borderRadius;
  final bool animate;

  const AnimatedGradientBorder({
    super.key,
    required this.child,
    required this.size,
    this.borderWidth = 2.5,
    required this.borderRadius,
    this.animate = true,
  });

  @override
  State<AnimatedGradientBorder> createState() => _AnimatedGradientBorderState();
}

class _AnimatedGradientBorderState extends State<AnimatedGradientBorder>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    );
    if (widget.animate) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedGradientBorder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate != oldWidget.animate) {
      if (widget.animate) {
        _controller.repeat();
      } else {
        _controller.stop();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double innerRadius = (widget.borderRadius - widget.borderWidth).clamp(
      0.0,
      widget.borderRadius,
    );

    if (!widget.animate) {
      return Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.2),
            width: 1.5,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.6),
              blurRadius: 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(innerRadius),
          child: widget.child,
        ),
      );
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final angle = _controller.value * 2 * math.pi;
        final alignment = Alignment(
          math.cos(angle) * 0.8,
          math.sin(angle) * 0.8,
        );
        final oppositeAlignment = Alignment(
          -math.cos(angle) * 0.8,
          -math.sin(angle) * 0.8,
        );

        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            gradient: LinearGradient(
              begin: alignment,
              end: oppositeAlignment,
              colors: const [Color(0xFFFF4081), Color(0xFF00B0FF)],
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFFF4081).withValues(alpha: 0.35),
                blurRadius: 12,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          padding: EdgeInsets.all(widget.borderWidth),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(innerRadius),
            child: widget.child,
          ),
        );
      },
    );
  }
}
