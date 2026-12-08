import 'package:flutter/material.dart';
import 'package:fasel_plus/core/theme/design_system.dart';

class MjFaselLogo extends StatelessWidget {
  const MjFaselLogo({
    super.key,
    this.width = 200,
    this.markRadius = 0,
    this.creativeMark = false,
  });

  final double width;
  final double markRadius;
  final bool creativeMark;

  @override
  Widget build(BuildContext context) {
    final mark = creativeMark
        ? _CreativeMjMark(radius: markRadius)
        : ClipRRect(
            borderRadius: BorderRadius.circular(markRadius),
            child: const Image(image: AssetImage('assets/images/icon.png')),
          );

    return Semantics(
      label: 'MJ Fasel',
      image: true,
      excludeSemantics: true,
      child: SizedBox(
        width: width,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            textDirection: TextDirection.ltr,
            children: [
              SizedBox.square(dimension: 60, child: mark),
              const SizedBox(width: 12),
              const Text(
                'FASEL',
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontFamily: 'ThmanyahSans',
                  fontSize: 41,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.2,
                  height: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CreativeMjMark extends StatelessWidget {
  const _CreativeMjMark({required this.radius});

  final double radius;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xFFFFC107),
      borderRadius: BorderRadius.circular(radius),
    ),
    child: const CustomPaint(
      painter: _MjMonogramPainter(),
      size: Size.square(60),
    ),
  );
}

class _MjMonogramPainter extends CustomPainter {
  const _MjMonogramPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 60, size.height / 60);

    final ink = Paint()
      ..color = const Color(0xFF111111)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final m = Path()
      ..moveTo(10, 43)
      ..lineTo(10, 17)
      ..lineTo(20, 29)
      ..lineTo(30, 17)
      ..lineTo(30, 43);
    canvas.drawPath(m, ink);

    final j = Path()
      ..moveTo(39, 17)
      ..lineTo(50, 17)
      ..lineTo(50, 35)
      ..cubicTo(50, 45, 39, 47, 38, 40);
    canvas.drawPath(j, ink);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MjMonogramPainter oldDelegate) => false;
}
