import 'package:flutter/material.dart';

import 'package:fasel_plus/core/widgets/app_cached_image.dart';

/// Paints Shooflive artwork once across its horizontal poster frame.
class LandscapePosterArt extends StatelessWidget {
  const LandscapePosterArt({super.key, required this.imageUrl});

  final String imageUrl;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF161616),
      child: AppCachedImage(imageUrl: imageUrl, fit: BoxFit.cover),
    );
  }
}
