import 'package:flutter/material.dart';

/// A premium, branded progress indicator for Fasel Plus.
/// Featuring rounded corners (StadiumBorder) and a subtle gradient.
class AppLoadingLine extends StatelessWidget {
  final double value; // 0.0 to 1.0
  final double height;
  final Color? color;
  final Color? backgroundColor;
  final bool animate;

  const AppLoadingLine({
    super.key,
    required this.value,
    this.height = 4,
    this.color,
    this.backgroundColor,
    this.animate = true,
  });

  @override
  Widget build(BuildContext context) {
    final themeColor = color ?? Theme.of(context).colorScheme.primary;
    final bg = backgroundColor ?? Colors.white12;

    return Container(
      height: height,
      width: double.infinity,
      decoration: ShapeDecoration(shape: const StadiumBorder(), color: bg),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final progressWidth = (value.clamp(0.0, 1.0) * constraints.maxWidth);

          return Stack(
            children: [
              AnimatedContainer(
                duration: Duration(milliseconds: animate ? 300 : 0),
                width: progressWidth,
                height: height,
                decoration: ShapeDecoration(
                  shape: const StadiumBorder(),
                  gradient: LinearGradient(
                    colors: [themeColor, themeColor.withValues(alpha: 0.8)],
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                  ),
                  shadows: [
                    BoxShadow(
                      color: themeColor.withValues(alpha: 0.2),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
