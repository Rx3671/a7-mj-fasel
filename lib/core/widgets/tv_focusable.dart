import 'package:flutter/material.dart';
import 'package:dpad_container/dpad_container.dart';

/// A TV-optimized focusable widget using the dpad_container library.
/// Shows a yellow border when focused for clear visual feedback.
class TVFocusable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final double scaleFactor;
  final Color? focusColor;
  final BorderRadius? borderRadius;
  final bool autofocus;

  const TVFocusable({
    super.key,
    required this.child,
    this.onPressed,
    this.focusNode,
    this.scaleFactor = 1.05,
    this.focusColor,
    this.borderRadius,
    this.autofocus = false,
  });

  @override
  State<TVFocusable> createState() => _TVFocusableState();
}

class _TVFocusableState extends State<TVFocusable> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    return DpadContainer(
      onClick: widget.onPressed != null ? () => widget.onPressed!() : () {},
      onFocus: (hasFocus) {
        setState(() {
          _isFocused = hasFocus;
        });
      },
      child: AnimatedScale(
        scale: _isFocused ? widget.scaleFactor : 1.0,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        child: GestureDetector(
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              borderRadius: widget.borderRadius ?? BorderRadius.circular(12),
              border: _isFocused
                  ? Border.all(
                      color:
                          widget.focusColor ??
                          const Color(0xFFFFC107), // Yellow
                      width: 4, // Thicker border for visibility
                    )
                  : Border.all(color: Colors.transparent, width: 4),
              boxShadow: _isFocused
                  ? [
                      BoxShadow(
                        color: (widget.focusColor ?? const Color(0xFFFFC107))
                            .withValues(alpha: 0.4),
                        blurRadius: 20,
                        spreadRadius: 2,
                      ),
                    ]
                  : [],
            ),
            child: ClipRRect(
              borderRadius: widget.borderRadius ?? BorderRadius.circular(12),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
