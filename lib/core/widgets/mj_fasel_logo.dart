import 'package:flutter/material.dart';
import 'package:fasel_plus/core/theme/design_system.dart';

/// MJ TV wordmark: a quiet film-frame mark with a cut-out play shape.
class MjFaselLogo extends StatelessWidget {
  const MjFaselLogo({
    super.key,
    this.width = 200,
    this.markRadius = 12,
    this.creativeMark = true,
  });

  final double width;
  final double markRadius;
  final bool creativeMark;

  @override
  Widget build(BuildContext context) {
    final mark = creativeMark
        ? _FaselMark(radius: markRadius)
        : _FaselMark(radius: markRadius);

    return Semantics(
      label: 'MJ TV',
      image: true,
      excludeSemantics: true,
      child: SizedBox(
        width: width,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            textDirection: TextDirection.rtl,
            children: [
              const Text(
                'MJ TV',
                textDirection: TextDirection.rtl,
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontFamily: 'ThmanyahSans',
                  fontSize: 42,
                  fontWeight: FontWeight.w600,
                  height: 1,
                ),
              ),
              const SizedBox(width: 14),
              SizedBox.square(dimension: 60, child: mark),
            ],
          ),
        ),
      ),
    );
  }
}

class _FaselMark extends StatelessWidget {
  const _FaselMark({required this.radius});

  final double radius;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.primary,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: const CustomPaint(painter: _FaselMarkPainter()),
      );
}

class _FaselMarkPainter extends CustomPainter {
  const _FaselMarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = AppColors.background
      ..style = PaintingStyle.fill;
    final line = Paint()
      ..color = AppColors.background
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;

    final left = size.width * .25;
    final right = size.width * .75;
    final top = size.height * .23;
    final bottom = size.height * .77;

    // Film-frame spine and two clean bars form a recognizable F.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(left, top, left + 5, bottom),
        const Radius.circular(2),
      ),
      ink,
    );
    canvas.drawLine(Offset(left + 2, top + 1), Offset(right, top + 1), line);
    canvas.drawLine(
      Offset(left + 2, size.height * .49),
      Offset(size.width * .64, size.height * .49),
      line,
    );

    // A small play cut-out gives the mark its streaming cue.
    final play = Path()
      ..moveTo(size.width * .62, size.height * .60)
      ..lineTo(size.width * .62, size.height * .78)
      ..lineTo(size.width * .80, size.height * .69)
      ..close();
    canvas.drawPath(play, ink);
  }

  @override
  bool shouldRepaint(covariant _FaselMarkPainter oldDelegate) => false;
}
