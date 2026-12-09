import 'package:flutter/material.dart';
import 'package:fasel_plus/core/theme/design_system.dart';

/// The single visual atom used by the MJ TV wordmark.
class MjTvMark extends StatelessWidget {
  const MjTvMark({
    super.key,
    this.size = 60,
    this.radius = 12,
  });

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
            color: AppColors.primary,
            borderRadius: BorderRadius.circular(radius),
          ),
          child: const CustomPaint(painter: _MjTvMarkPainter()),
        ),
      ),
    );
  }
}

class _MjTvMarkPainter extends CustomPainter {
  const _MjTvMarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = AppColors.background
      ..style = PaintingStyle.fill;
    final stroke = Paint()
      ..color = AppColors.background
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * .07
      ..strokeCap = StrokeCap.square
      ..strokeJoin = StrokeJoin.miter;

    final left = size.width * .23;
    final right = size.width * .77;
    final top = size.height * .25;
    final baseline = size.height * .70;

    // A compact M is the brand initial; the cut-out triangle is the viewing cue.
    final m = Path()
      ..moveTo(left, baseline)
      ..lineTo(left, top)
      ..lineTo(size.width * .50, size.height * .52)
      ..lineTo(right, top)
      ..lineTo(right, baseline);
    canvas.drawPath(m, stroke);

    final play = Path()
      ..moveTo(size.width * .42, size.height * .61)
      ..lineTo(size.width * .42, size.height * .80)
      ..lineTo(size.width * .66, size.height * .705)
      ..close();
    canvas.drawPath(play, ink);
  }

  @override
  bool shouldRepaint(covariant _MjTvMarkPainter oldDelegate) => false;
}
