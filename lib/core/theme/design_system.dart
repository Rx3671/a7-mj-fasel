import 'package:flutter/material.dart';

/// Centralized Design System for Fasel+ Flutter App.
/// All measurements, colors, typography tokens, and spacing parameters should be derived here.
class AppColors {
  AppColors._();

  // Premium Dark HSL Palette representation
  static const Color background = Color(0xFF08080A); // Pitch Black
  static const Color surface = Color(0xFF121216);    // Deep Dark Grey
  static const Color surfaceElevated = Color(0xFF1E1E24); // Lighter Grey
  
  static const Color primary = Color(0xFFFFC107);   // Gold Accent
  static const Color primaryMuted = Color(0xFFFFD54F);
  static const Color accent = Color(0xFFE50914);    // Netflix Red for alerts/critical UI
  
  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFF8E8E93);
  static const Color textMuted = Color(0xFF55555A);
  
  static const Color onSurface = textPrimary;
  static const Color onSurfaceSecondary = textSecondary;
  
  static const Color border = Color(0xFF2C2C35);
  static const Color glassBackground = Color(0x33000000);
}

class AppSpacing {
  AppSpacing._();

  static const double xxs = 4.0;
  static const double xs = 8.0;
  static const double sm = 12.0;
  static const double md = 16.0;
  static const double lg = 24.0;
  static const double xl = 32.0;
  static const double xxl = 48.0;
}

class AppRadius {
  AppRadius._();

  static const double xs = 4.0;
  static const double sm = 8.0;
  static const double md = 12.0;
  static const double lg = 16.0;
  static const double xl = 24.0;
  static const double circular = 999.0;
}

class AppShadows {
  AppShadows._();

  static List<BoxShadow> get poster => [
        const BoxShadow(
          color: Color(0x8C000000),
          blurRadius: 10.0,
          offset: Offset(0, 4),
        ),
      ];

  static List<BoxShadow> get text => [
        const BoxShadow(
          color: Colors.black,
          blurRadius: 6.0,
          offset: Offset(0, 2),
        ),
      ];

  static List<BoxShadow> get glass => [
        const BoxShadow(
          color: Color(0x33000000),
          blurRadius: 8.0,
          offset: Offset(0, 2),
        ),
      ];
}

class AppGradients {
  AppGradients._();

  static const LinearGradient heroOverlay = LinearGradient(
    begin: Alignment.bottomCenter,
    end: Alignment.topCenter,
    colors: [
      AppColors.background,
      Colors.black87,
      Colors.black45,
      Colors.transparent,
    ],
    stops: [0.0, 0.35, 0.65, 1.0],
  );

  static const LinearGradient posterOverlay = LinearGradient(
    begin: Alignment.bottomCenter,
    end: Alignment.topCenter,
    colors: [
      Colors.transparent,
      Colors.transparent,
      Colors.transparent,
    ],
    stops: [0.0, 0.5, 1.0],
  );

  static const LinearGradient ambientHighlight = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color(0x22FFC107),
      Colors.transparent,
    ],
  );

  static LinearGradient get brandBackground => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          const Color(0xFFFF4081).withValues(alpha: 0.15),
          const Color(0xFF00B0FF).withValues(alpha: 0.15),
        ],
      );
}

class AppTypography {
  AppTypography._();

  static TextStyle get display => const TextStyle(
        fontFamily: 'ThmanyahSans',
        fontWeight: FontWeight.w900,
        color: AppColors.textPrimary,
        height: 1.1,
      );

  static TextStyle get heading => const TextStyle(
        fontFamily: 'ThmanyahSans',
        fontWeight: FontWeight.bold,
        color: AppColors.textPrimary,
        height: 1.2,
      );

  static TextStyle get title => const TextStyle(
        fontFamily: 'ThmanyahSans',
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
      );

  static TextStyle get body => const TextStyle(
        fontFamily: 'ThmanyahSans',
        fontWeight: FontWeight.normal,
        color: AppColors.textSecondary,
        height: 1.4,
      );

  static TextStyle get label => const TextStyle(
        fontFamily: 'ThmanyahSans',
        fontWeight: FontWeight.w500,
        color: AppColors.textMuted,
      );
}
