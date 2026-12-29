import 'package:flutter/material.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';

/// A premium, adaptive poster card matching Netflix visual rhythm.
/// Enforces a strict 2:3 aspect ratio, scale-aware sizing, drop shadow,
/// and smooth micro-animations.
class AdaptivePoster extends StatefulWidget {
  final String imageUrl;
  final String title;
  final String? subtitle;
  final double? resumePercentage;
  final VoidCallback onTap;
  final double? customWidth;
  final double? customHeight;
  final String? heroTag;
  final Widget? overlayButton;

  const AdaptivePoster({
    super.key,
    required this.imageUrl,
    required this.title,
    this.subtitle,
    this.resumePercentage,
    required this.onTap,
    this.customWidth,
    this.customHeight,
    this.heroTag,
    this.overlayButton,
  });

  @override
  State<AdaptivePoster> createState() => _AdaptivePosterState();
}

class _AdaptivePosterState extends State<AdaptivePoster>
    with SingleTickerProviderStateMixin {
  late AnimationController _animController;
  late Animation<double> _scaleAnimation;
  bool _isHovered = false;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
    );
    _scaleAnimation = Tween<double>(begin: 1.0, end: 0.96).animate(
      CurvedAnimation(parent: _animController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  void _onTapDown(TapDownDetails details) {
    _animController.forward();
  }

  void _onTapUp(TapUpDetails details) {
    _animController.reverse();
  }

  void _onTapCancel() {
    _animController.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final scaleFactor = context.scale;
    // Calculate adaptive width based on design system standards if not supplied
    final width =
        widget.customWidth ??
        (context.isPhone
            ? 110.0 * scaleFactor
            : (context.isTablet ? 150.0 * scaleFactor : 180.0 * scaleFactor));
    // Default to a premium movie poster aspect ratio (~0.71) if custom height is not provided
    final height = widget.customHeight ?? (width * 1.4);

    Widget cardContent = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadows.poster,
        border: Border.all(color: AppColors.border, width: 1.0),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Poster Image
          // Contain keeps the whole poster visible: source artwork is 400×578
          // or 400×600 and cover was slicing the top and bottom off.
          ColoredBox(
            color: AppColors.surface,
            child: AppCachedImage(
              imageUrl: widget.imageUrl,
              fit: BoxFit.contain,
              width: width,
              height: height,
            ),
          ),

          // Hover Overlay Highlight (transparent/no-gradient)
          if (_isHovered)
            Container(
              decoration: const BoxDecoration(color: Colors.transparent),
            ),

          // Bottom Info Overlay & Progress Indicator
          if (widget.title.isNotEmpty ||
              (widget.subtitle != null && widget.subtitle!.isNotEmpty) ||
              (widget.resumePercentage != null && widget.resumePercentage! > 0))
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: AppGradients.posterOverlay,
                ),
                padding: EdgeInsets.symmetric(
                  horizontal: context.dp(6.0),
                  vertical: context.dp(8.0),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.title.isNotEmpty)
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: AppTypography.title.copyWith(
                          fontSize: context.sp(11.0),
                          fontWeight: FontWeight.bold,
                          shadows: AppShadows.text,
                        ),
                      ),
                    if (widget.subtitle != null &&
                        widget.subtitle!.isNotEmpty) ...[
                      SizedBox(height: context.dp(2.0)),
                      Text(
                        widget.subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: AppTypography.body.copyWith(
                          fontSize: context.sp(9.0),
                          color: AppColors.textSecondary,
                          shadows: AppShadows.text,
                        ),
                      ),
                    ],
                    if (widget.resumePercentage != null &&
                        widget.resumePercentage! > 0) ...[
                      SizedBox(height: context.dp(6.0)),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(AppRadius.circular),
                        child: LinearProgressIndicator(
                          value: widget.resumePercentage!,
                          backgroundColor: Colors.white24,
                          color: AppColors.primary,
                          minHeight: context.dp(3.0),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

          // Action overlays if any
          if (widget.overlayButton != null) widget.overlayButton!,
        ],
      ),
    );

    if (widget.heroTag != null) {
      cardContent = Hero(tag: widget.heroTag!, child: cardContent);
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTapDown: _onTapDown,
        onTapUp: _onTapUp,
        onTapCancel: _onTapCancel,
        onTap: widget.onTap,
        child: ScaleTransition(scale: _scaleAnimation, child: cardContent),
      ),
    );
  }
}
