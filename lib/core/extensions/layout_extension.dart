import 'dart:math';
import 'package:flutter/material.dart';

/// Extension on BuildContext to retrieve responsive scaling attributes
extension ResponsiveLayout on BuildContext {
  /// Responsive scaling factor based on the base screen width of 390px.
  /// Supports up to 4K / ultra-wide monitors (clamped to 3.0 max).
  double get scale {
    final width = MediaQuery.sizeOf(this).width;
    return min(width / 390.0, 3.0);
  }

  /// Scale a double value dynamically for layout constraints
  double dp(double value) => value * scale;

  /// Scale a double value dynamically for font sizes.
  /// Font sizes have a softer ceiling so text doesn't become too large on big screens.
  double sp(double value) {
    final width = MediaQuery.sizeOf(this).width;
    // Softer scaling for fonts: caps earlier to keep readability
    final fontScale = min(width / 390.0, 2.2);
    return value * fontScale;
  }

  /// Helper to check if screen is phone size (< 600px)
  bool get isPhone => MediaQuery.sizeOf(this).width < 600;

  /// Helper to check if screen is tablet size (600–1023px)
  bool get isTablet =>
      MediaQuery.sizeOf(this).width >= 600 &&
      MediaQuery.sizeOf(this).width < 1024;

  /// Helper to check if screen is desktop / large tablet (1024–1439px)
  bool get isDesktop => MediaQuery.sizeOf(this).width >= 1024 &&
      MediaQuery.sizeOf(this).width < 1440;

  /// Helper to check if screen is wide desktop / large monitor (1440–1919px)
  bool get isWide => MediaQuery.sizeOf(this).width >= 1440 &&
      MediaQuery.sizeOf(this).width < 1920;

  /// Helper to check if screen is ultra-wide / 4K (≥ 1920px)
  bool get isUltraWide => MediaQuery.sizeOf(this).width >= 1920;

  /// Helper to check if screen is at least desktop (≥ 1024px)
  bool get isDesktopOrLarger => MediaQuery.sizeOf(this).width >= 1024;

  /// Dynamic grid column counts based on screen width breakpoints
  int get gridColumns {
    final width = MediaQuery.sizeOf(this).width;
    if (width >= 1920) return 10; // Ultra-wide / 4K
    if (width >= 1440) return 8;  // Wide desktop
    if (width >= 1024) return 6;  // Large tablet / Desktop
    if (width >= 600) return 5;   // Small tablet
    return 3;                     // Phone
  }

  /// Dynamic grid spacing based on screen scale
  double get gridSpacing => dp(8.0).clamp(6.0, 12.0);

  double get posterRowSpacing => isPhone ? 6.0 : 8.0;

  /// Maximum content width, so a tablet or desktop column does not stretch a
  /// phone layout across the whole screen.
  ///
  /// Only the very wide windows were capped before, which left tablets — where
  /// the problem is worst — with full-bleed rows and very long text lines.
  double get maxContentWidth {
    final width = MediaQuery.sizeOf(this).width;
    if (width >= 1920) return 1800.0;
    if (width >= 1440) return 1400.0;
    if (width >= 1024) return 1100.0;
    if (width >= 600) return 760.0;
    return double.infinity;
  }

  /// Scale for touch targets and chrome (buttons, icon sizes, control circles).
  ///
  /// A 40 px tap target is correct on a phone and reads as a dot on a tablet.
  /// Kept modest so a control never crowds the screen it sits on.
  double get uiScale {
    final width = MediaQuery.sizeOf(this).width;
    if (width >= 1024) return 1.35;
    if (width >= 600) return 1.22;
    return 1.0;
  }

  /// Responsive horizontal padding for full-width containers
  double get horizontalPagePadding {
    final width = MediaQuery.sizeOf(this).width;
    if (width >= 1920) return 80.0;
    if (width >= 1440) return 56.0;
    if (width >= 1024) return 32.0;
    if (width >= 600) return 20.0;
    return 12.0;
  }
}

/// Extensions on numeric types to write declarative scaling statements (e.g. 16.dp, 24.sp)
extension SizingExtension on num {
  /// Scales the number as a layout dimension (density pixels) based on screen scale
  double dp(BuildContext context) => this * context.scale;

  /// Scales the number as a text dimension (sp) based on screen scale
  double sp(BuildContext context) => this * context.scale;
}
