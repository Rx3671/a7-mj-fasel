import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/theme/design_system.dart';

/// A TV-optimized text field that requires explicit click (Enter/OK) to open keyboard.
class TVTextField extends StatefulWidget {
  final TextEditingController controller;
  final String placeholder;
  final IconData icon;
  final bool obscureText;
  final TextInputType? keyboardType;
  final Widget? suffixIcon;
  final TextInputAction textInputAction;

  const TVTextField({
    super.key,
    required this.controller,
    required this.placeholder,
    required this.icon,
    this.obscureText = false,
    this.keyboardType,
    this.suffixIcon,
    this.textInputAction = TextInputAction.next,
  });

  @override
  State<TVTextField> createState() => _TVTextFieldState();
}

class _TVTextFieldState extends State<TVTextField> {
  final FocusNode _textFieldFocus = FocusNode();
  bool _isFocused = false;

  @override
  void initState() {
    super.initState();
    _textFieldFocus.addListener(_onFocusChange);
  }

  @override
  void dispose() {
    _textFieldFocus.removeListener(_onFocusChange);
    _textFieldFocus.dispose();
    super.dispose();
  }

  void _onFocusChange() => setState(() => _isFocused = _textFieldFocus.hasFocus);

  @override
  Widget build(BuildContext context) {
    final isSmallScreen = MediaQuery.sizeOf(context).width < 600;
    final verticalPadding = isSmallScreen ? 13.0 : 16.0;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _isFocused ? AppColors.primary : AppColors.border,
          width: _isFocused ? 1.5 : 1,
        ),
      ),
      child: CupertinoTextField(
        controller: widget.controller,
        focusNode: _textFieldFocus,
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.left,
        placeholder: widget.placeholder,
        placeholderStyle: const TextStyle(
          color: AppColors.textSecondary,
          fontSize: 15,
          fontFamily: 'ThmanyahSans',
        ),
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 16,
          fontFamily: 'ThmanyahSans',
        ),
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: verticalPadding),
        prefix: Padding(
          padding: const EdgeInsetsDirectional.only(start: 16, end: 10),
          child: Icon(
            widget.icon,
            color: _isFocused ? AppColors.primary : AppColors.textSecondary,
            size: 19,
          ),
        ),
        suffix: widget.suffixIcon == null
            ? null
            : Padding(
                padding: const EdgeInsetsDirectional.only(start: 10, end: 14),
                child: widget.suffixIcon,
              ),
        obscureText: widget.obscureText,
        keyboardType: widget.keyboardType,
        textInputAction: widget.textInputAction,
        decoration: null,
        cursorColor: AppColors.primary,
      ),
    );
  }
}
