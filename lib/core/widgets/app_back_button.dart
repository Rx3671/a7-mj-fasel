import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

class AppBackButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final Color iconColor;
  final double size;

  const AppBackButton({
    super.key,
    this.onPressed,
    this.iconColor = Colors.white,
    this.size = 28,
  });

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      onPressed: onPressed ?? () => Navigator.pop(context),
      child: Container(
        width: size + 12,
        height: size + 12,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.5),
          shape: BoxShape.circle,
        ),
        child: Icon(CupertinoIcons.back, color: iconColor, size: size),
      ),
    );
  }
}
