import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:fasel_plus/core/theme/design_system.dart';

/// The single visual atom used by the MJ TV wordmark.
///
/// Designed as a "transmission plate": a hairline-ruled plate holding an
/// interlocked MJ monogram riding on a signal sweep. Deliberately outlined
/// rather than a solid filled tile, so it reads as broadcast equipment, not a
/// generic filled app box.
class MjTvMark extends StatelessWidget {
  const MjTvMark({super.key, this.size = 60, this.radius = 12});

  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'MJ TV mark',
      image: true,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(radius),
          ),
          child: CustomPaint(painter: _MjTvMarkPainter(radius: radius)),
        ),
      ),
    );
  }
}

class _MjTvMarkPainter extends CustomPainter {
  const _MjTvMarkPainter({required this.radius});

  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final gold = Paint()
      ..color = AppColors.primary
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final dim = Paint()
      ..color = AppColors.primary.withValues(alpha: 0.38)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    // Outer hairline plate, echoing the tile radius.
    gold.strokeWidth = math.max(1.5, size.width * 0.045);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          gold.strokeWidth / 2,
          gold.strokeWidth / 2,
          size.width - gold.strokeWidth,
          size.height - gold.strokeWidth,
        ),
        Radius.circular(radius - gold.strokeWidth / 2),
      ),
      gold,
    );

    // A faint inner frame gives the plate depth without a glow.
    dim.strokeWidth = math.max(0.8, size.width * 0.016);
    final inset = size.width * 0.14;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          inset,
          inset,
          size.width - inset * 2,
          size.height - inset * 2,
        ),
        Radius.circular(math.max(2, radius - inset)),
      ),
      dim,
    );

    final s = size.width / 100; // design-grid scale
    gold.strokeWidth = math.max(2.0, 6.4 * s);

    // Interlocked "MJ": the M peaks lean forward; the J curves back under
    // them so the two initials share one motion.
    final m = Path()
      ..moveTo(20 * s, 66 * s)
      ..lineTo(20 * s, 33 * s)
      ..lineTo(37 * s, 52 * s)
      ..lineTo(54 * s, 33 * s)
      ..lineTo(54 * s, 62 * s);
    canvas.drawPath(m, gold);

    final j = Path()
      ..moveTo(64 * s, 33 * s)
      ..lineTo(64 * s, 57 * s)
      ..quadraticBezierTo(64 * s, 68 * s, 54 * s, 68 * s);
    canvas.drawPath(j, gold);

    // Signal sweep: the tuned-channel underline that grounds the monogram.
    gold.strokeWidth = math.max(1.6, 4.4 * s);
    canvas.drawLine(Offset(22 * s, 80 * s), Offset(58 * s, 80 * s), gold);
    dim.strokeWidth = gold.strokeWidth;
    canvas.drawLine(Offset(64 * s, 80 * s), Offset(78 * s, 80 * s), dim);
  }

  @override
  bool shouldRepaint(covariant _MjTvMarkPainter oldDelegate) =>
      oldDelegate.radius != radius;
}
