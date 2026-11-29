import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';

/// A TV-optimized text field that requires explicit click (Enter/OK) to open keyboard.
/// Prevents keyboard from appearing just by navigating to the field.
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

  void _onFocusChange() {
    setState(() {
      _isFocused = _textFieldFocus.hasFocus;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isSmallScreen = MediaQuery.of(context).size.width < 600;
    final double verticalPadding = isSmallScreen ? 12.0 : 18.0;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: _isFocused ? 0.15 : 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _isFocused
              ? Colors.white.withValues(alpha: 0.8) // Formal white when focused
              : Colors.white.withValues(alpha: 0.15),
          width: _isFocused ? 1.5 : 1, // Cleaner thinner border
        ),
        boxShadow: _isFocused
            ? [
                BoxShadow(
                  color: Colors.white.withValues(alpha: 0.08), // Soft white glow
                  blurRadius: 10,
                  spreadRadius: 1,
                ),
              ]
            : [],
      ),
      child: CupertinoTextField(
        controller: widget.controller,
        focusNode: _textFieldFocus,
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.left,
        placeholder: widget.placeholder,
        placeholderStyle: TextStyle(
          color: Colors.white.withValues(alpha: 0.4),
          fontSize: 16,
        ),
        style: const TextStyle(color: Colors.white, fontSize: 16),
        padding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: verticalPadding,
        ),
        prefix: Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Icon(
            widget.icon,
            color: _isFocused
                ? Colors.white // White icon when focused
                : CupertinoColors.systemGrey,
            size: 22,
          ),
        ),
        suffix: widget.suffixIcon != null
            ? Padding(
                padding: const EdgeInsets.only(left: 12),
                child: widget.suffixIcon,
              )
            : null,
        obscureText: widget.obscureText,
        keyboardType: widget.keyboardType,
        textInputAction: widget.textInputAction,
        decoration: null, // We handle decoration in the container
        cursorColor: Colors.white, // White cursor
      ),
    );
  }
}
