import 'dart:math' as math;
import 'package:flutter/material.dart';

class AppLoader extends StatefulWidget {
  static const double large = 48.0;
  static const double medium = 32.0;
  static const double small = 24.0;
  static const double tiny = 16.0;

  final double? size;
  final bool centered;
  final Color? color;

  const AppLoader({
    super.key,
    this.size,
    this.centered = true,
    this.color,
  });

  @override
  State<AppLoader> createState() => _AppLoaderState();
}

class _AppLoaderState extends State<AppLoader> with SingleTickerProviderStateMixin {
  late AnimationController _rotationController;

  @override
  void initState() {
    super.initState();
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000), // Speed of loop rotation
    )..repeat();
  }

  @override
  void dispose() {
    _rotationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;
    final responsiveSize = (screenSize.width * 0.12).clamp(32.0, 44.0);
    final double finalSize = widget.size ?? responsiveSize;
    final double strokeWidth = (finalSize / 20).clamp(1.5, 2.5);
    final themeColor = widget.color ?? Colors.white;

    Widget loader = RotationTransition(
      turns: _rotationController,
      child: SizedBox(
        width: finalSize,
        height: finalSize,
        child: CustomPaint(
          painter: _GradientCircularProgressPainter(
            strokeWidth: strokeWidth,
            color: themeColor,
          ),
        ),
      ),
    );

    if (widget.centered) {
      return Center(child: loader);
    }
    return loader;
  }
}

class _GradientCircularProgressPainter extends CustomPainter {
  final double strokeWidth;
  final Color color;

  _GradientCircularProgressPainter({
    required this.strokeWidth,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    // Use a SweepGradient to get a premium gradient loop
    paint.shader = SweepGradient(
      colors: [
        color,
        color.withValues(alpha: 0.6),
        color.withValues(alpha: 0.05), // Fade to transparent at the tail of the loop
      ],
      stops: const [0.0, 0.6, 1.0],
    ).createShader(rect);

    // Draw the loader arc (approx 80% of full circle)
    canvas.drawArc(
      rect.deflate(strokeWidth / 2),
      0.0,
      2 * math.pi * 0.80,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
