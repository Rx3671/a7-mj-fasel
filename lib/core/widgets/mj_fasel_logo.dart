import 'package:flutter/material.dart';
import 'package:fasel_plus/core/widgets/molecules/mj_tv_wordmark.dart';

/// Backwards-compatible entry point for the MJ TV brand molecule.
class MjFaselLogo extends StatelessWidget {
  const MjFaselLogo({
    super.key,
    this.width = 200,
    this.markRadius = 12,
    this.creativeMark = true,
  });

  final double width;
  final double markRadius;

  /// Retained for existing call sites; the rebuilt mark is always vector-based.
  final bool creativeMark;

  @override
  Widget build(BuildContext context) {
    return MjTvWordmark(width: width, markRadius: markRadius);
  }
}
