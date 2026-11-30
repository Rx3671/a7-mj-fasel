import 'package:flutter/material.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';

// Single source of truth for colours: this file used to declare a conflicting
// AppColors (#000000 background / #1C1C1E surface) that diverged from
// design_system.dart (#08080A / #121216), forcing call sites to `hide` one of
// them. Re-export the design-system class so every importer resolves to it.
export 'package:fasel_plus/core/theme/design_system.dart' show AppColors;

/// Responsive breakpoints for phone / tablet / desktop / wide / ultra-wide
class AppBreakpoints {
  static const double tablet = 600.0;
  static const double tabletLarge = 1024.0;
  static const double wide = 1440.0;
  static const double ultraWide = 1920.0;

  static bool isPhone(double width) => width < tablet;
  static bool isTablet(double width) => width >= tablet && width < tabletLarge;
  static bool isLargeTablet(double width) => width >= tabletLarge && width < wide;
  static bool isWide(double width) => width >= wide && width < ultraWide;
  static bool isUltraWide(double width) => width >= ultraWide;

  // Convenience — "at least" helpers
  static bool isTabletOrLarger(double width) => width >= tablet;
  static bool isDesktopOrLarger(double width) => width >= tabletLarge;
  static bool isWideOrLarger(double width) => width >= wide;
}

class AppSizes {
  // Margins & Padding
  static const double paddingSmall = 8.0;
  static const double paddingMedium = 16.0;
  static const double paddingLarge = 24.0;
  static const double paddingXLarge = 32.0;

  // Font Sizes
  static const double h1 = 28.0;
  static const double h2 = 24.0;
  static const double h3 = 20.0;
  static const double bodyLarge = 16.0;
  static const double bodyMedium = 14.0;
  static const double bodySmall = 12.0;

  // Radius
  static const double radiusSmall = 8.0;
  static const double radiusMedium = 12.0;
  static const double radiusLarge = 16.0;
  static const double radiusCircular = 100.0;

  /// Maximum width of centered content on very wide screens.
  static const double maxContentWidth = 1600.0;

  // Responsive helper (legacy — 2 tiers)
  static double responsive(BuildContext context, double mobile, double tablet) {
    return MediaQuery.of(context).size.width < 600 ? mobile : tablet;
  }

  /// 3-tier responsive: phone → tablet → large tablet (iPad Pro 12.9")
  static double responsiveValue(
    BuildContext context,
    double phone,
    double tablet, [
    double? tabletLarge,
    double? wide,
    double? ultraWide,
  ]) {
    final w = MediaQuery.of(context).size.width;
    if (w >= AppBreakpoints.ultraWide) return ultraWide ?? wide ?? tabletLarge ?? tablet;
    if (w >= AppBreakpoints.wide) return wide ?? tabletLarge ?? tablet;
    if (w >= AppBreakpoints.tabletLarge) return tabletLarge ?? tablet;
    if (w >= AppBreakpoints.tablet) return tablet;
    return phone;
  }

  /// Integer version for grid cross-axis counts etc.
  static int responsiveInt(
    BuildContext context,
    int phone,
    int tablet, [
    int? tabletLarge,
    int? wide,
    int? ultraWide,
  ]) {
    final w = MediaQuery.of(context).size.width;
    if (w >= AppBreakpoints.ultraWide) return ultraWide ?? wide ?? tabletLarge ?? tablet;
    if (w >= AppBreakpoints.wide) return wide ?? tabletLarge ?? tablet;
    if (w >= AppBreakpoints.tabletLarge) return tabletLarge ?? tablet;
    if (w >= AppBreakpoints.tablet) return tablet;
    return phone;
  }

  // ─────────────────────────────────────────────────
  //  FLUID POSTER SIZING (proportional to screen width)
  // ─────────────────────────────────────────────────

  /// Standard poster card width — scales with screen width.
  /// Shows ~2-3 cards on phone, ~3-4 on tablet, ~4-5 on desktop, ~5-6 on wide, ~7 on ultra-wide.
  ///
  /// Widths were raised again because four narrow posters per row read as tall
  /// slivers rather than posters. Fewer, wider cards at the same 1 : 1.24 ratio
  /// show the artwork at a comfortable size.
  static double posterWidth(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    double cardWidth;
    if (w >= AppBreakpoints.ultraWide) {
      cardWidth = 185.0;
    } else if (w >= AppBreakpoints.wide) {
      cardWidth = 173.0;
    } else if (w >= AppBreakpoints.tabletLarge) {
      cardWidth = 164.0;
    } else if (w >= AppBreakpoints.tablet) {
      cardWidth = 156.0;
    } else {
      cardWidth = 118.0;
    }
    // Gentle scale boost — avoid too much scaling on large screens
    final scaleBoost = (context.scale - 1.0) * 0.10;
    final baseWidthCalculated = (cardWidth * (0.88 + scaleBoost)).clamp(116.0, 250.0);
    return baseWidthCalculated * 1.05;
  }

  /// Aspect ratio every poster card uses: width / height.
  ///
  /// One value for the whole app. Home rows, the explore grid, my list, recent,
  /// history, recommendations and person credits all read it, so a poster looks
  /// the same size everywhere instead of each screen choosing 0.67, 2:3 or 1.24.
  static const double posterAspectRatio = 1.0 / 1.45;

  /// Number of poster columns that keeps each card at [posterWidth].
  ///
  /// Screens that used a hard-coded column count (3 on phone, 5 on tablet …)
  /// produced cards a different size from the home rows. This picks the count
  /// whose resulting card width is **closest** to [posterWidth] instead of the
  /// most that fit: flooring the division chose 2 wide columns on a phone where
  /// 3 narrow ones match the home rows far better.
  static int posterColumns(
    BuildContext context, {
    double? horizontalPadding,
    double? spacing,
  }) {
    // Default to the same scaled values the grid uses. Before, the grid passed
    // `context.dp(20)` / `context.gridSpacing` while the row helpers assumed a
    // flat 20 / 12, so the two surfaces agreed on a phone and drifted ~14% apart
    // on a wider window.
    final pad = horizontalPadding ?? context.dp(20.0);
    final gap = spacing ?? context.gridSpacing;

    final available = MediaQuery.sizeOf(context).width - (pad * 2);
    if (available <= 0) return 1;

    final target = posterWidth(context);
    var best = 1;
    var bestDelta = double.infinity;

    for (var count = 1; count <= 12; count++) {
      final cardWidth = (available - (count - 1) * gap) / count;
      if (cardWidth <= 0) continue;
      final delta = (cardWidth - target).abs();
      if (delta < bestDelta) {
        bestDelta = delta;
        best = count;
      }
    }
    return best;
  }

  /// Frame ratio of a row card (home, films, series, anime, TV shows).
  ///
  /// Shorter than [posterAspectRatio], which the browse grid keeps as the
  /// artwork's own 1 : 1.45. A horizontally scrolling row wants a wider, shorter
  /// card than a browsing grid, and the two are deliberately different sizes.
  static const double rowPosterAspectRatio = 1.0 / 1.18;

  /// Row card width — wider than [posterWidth].
  static double rowPosterWidth(BuildContext context) =>
      posterWidth(context) * 1.12;

  /// Row card height, derived from [rowPosterWidth].
  static double rowPosterHeight(BuildContext context) =>
      rowPosterWidth(context) / rowPosterAspectRatio;

  /// Standard poster card height — the size the browse grid renders.
  static double posterHeight(BuildContext context) {
    return posterWidth(context) / posterAspectRatio;
  }

  /// How many fixed-size posters fit on one line.
  static int posterPerRow(
    BuildContext context, {
    double horizontalPadding = 0,
    double? spacing,
  }) {
    final gap = spacing ?? context.gridSpacing;
    final usable = MediaQuery.sizeOf(context).width - (horizontalPadding * 2);
    if (usable <= 0) return 1;
    final count = ((usable + gap) / (posterWidth(context) + gap)).floor();
    return count.clamp(1, 12);
  }


  /// Continue-watching card width (wider landscape aspect).
  static double continuePosterWidth(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    if (w >= AppBreakpoints.ultraWide) {
      return (w * 0.14).clamp(260.0, 340.0);
    } else if (w >= AppBreakpoints.wide) {
      return (w * 0.16).clamp(240.0, 310.0);
    } else if (w >= AppBreakpoints.tabletLarge) {
      return (w * 0.22).clamp(220.0, 290.0);
    } else if (w >= AppBreakpoints.tablet) {
      return (w * 0.28).clamp(175.0, 250.0);
    }
    return (w * 0.37).clamp(130.0, 165.0);
  }

  /// Section height — fluid, proportional to screen width.
  static double posterSectionHeight(BuildContext context, {bool isContinueWatching = false}) {
    if (isContinueWatching) {
      final w = MediaQuery.of(context).size.width;
      if (w >= AppBreakpoints.ultraWide) return (w * 0.16).clamp(380.0, 480.0);
      if (w >= AppBreakpoints.wide) return (w * 0.18).clamp(340.0, 430.0);
      if (w >= AppBreakpoints.tabletLarge) return (w * 0.32).clamp(310.0, 400.0);
      if (w >= AppBreakpoints.tablet) return (w * 0.35).clamp(255.0, 320.0);
      return (w * 0.55).clamp(195.0, 225.0);
    } else {
      return posterHeight(context) + context.dp(24.0).clamp(16.0, 40.0);
    }
  }

  /// Details page header poster width.
  static double detailsPosterWidth(BuildContext context) {
    final isLandscape = MediaQuery.of(context).orientation == Orientation.landscape;
    if (isLandscape) {
      return (MediaQuery.of(context).size.height * 0.28).clamp(80.0, 130.0);
    }
    final w = MediaQuery.of(context).size.width;
    if (w >= AppBreakpoints.ultraWide) return (w * 0.105).clamp(190.0, 250.0);
    if (w >= AppBreakpoints.wide) return (w * 0.126).clamp(175.0, 230.0);
    if (w >= AppBreakpoints.tabletLarge) return (w * 0.168).clamp(163.0, 210.0);
    if (w >= AppBreakpoints.tablet) return (w * 0.19).clamp(137.0, 178.0);
    // Phone: 0.30 / 122 (was 0.28 / 120) — a slightly wider header poster.
    return (w * 0.30).clamp(105.0, 126.0);
  }

  /// Skeleton placeholder card width.
  static double skeletonCardWidth(BuildContext context) {
    return posterWidth(context) * 0.92;
  }
}











