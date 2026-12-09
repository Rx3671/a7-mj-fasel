import 'package:flutter/material.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/widgets/atoms/mj_tv_mark.dart';

/// Reusable MJ TV brand molecule: wordmark plus the mark atom.
class MjTvWordmark extends StatelessWidget {
  const MjTvWordmark({
    super.key,
    this.width = 200,
    this.markRadius = 12,
  });

  final double width;
  final double markRadius;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'MJ TV',
      image: true,
      excludeSemantics: true,
      child: SizedBox(
        width: width,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            textDirection: TextDirection.ltr,
            children: [
              const Text(
                'MJ TV',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontFamily: 'ThmanyahSans',
                  fontSize: 42,
                  fontWeight: FontWeight.w500,
                  height: 1,
                  letterSpacing: .4,
                ),
              ),
              const SizedBox(width: 14),
              MjTvMark(size: 60, radius: markRadius),
            ],
          ),
        ),
      ),
    );
  }
}
