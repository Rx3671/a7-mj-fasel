import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/theme/design_system.dart';

/// Shared auth composition inspired by the supplied indigo/mint reference while
/// retaining the MJTV mark and the app's existing Arabic typeface.
class AuthScreenShell extends StatelessWidget {
  const AuthScreenShell({
    super.key,
    required this.title,
    required this.subtitle,
    required this.child,
    this.allowBack = false,
    this.onBack,
  });

  final String title;
  final String subtitle;
  final Widget child;
  final bool allowBack;
  final VoidCallback? onBack;

  static const _ink = AppColors.textPrimary;
  static const _mutedInk = AppColors.textSecondary;
  static const _panel = AppColors.surface;

  @override
  Widget build(BuildContext context) {
    final inheritedTheme = Theme.of(context);
    return Theme(
      data: inheritedTheme.copyWith(
        textTheme: inheritedTheme.textTheme.apply(fontFamily: 'ThmanyahSans'),
      ),
      child: Scaffold(
        backgroundColor: AppColors.background,
        resizeToAvoidBottomInset: true,
        body: LayoutBuilder(
          builder: (context, constraints) {
            final maxWidth = constraints.maxWidth >= 900 ? 470.0 : 540.0;
            return Stack(
              children: [
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          AppColors.background,
                          AppColors.surface,
                          AppColors.background,
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: -150,
                  right: -100,
                  child: _GlowOrb(color: Color(0x16FFFFFF), size: 360),
                ),
                Positioned(
                  bottom: -190,
                  left: -140,
                  child: _GlowOrb(color: Color(0x332C2C35), size: 390),
                ),
                SafeArea(
                  child: LayoutBuilder(
                    builder: (context, viewportConstraints) {
                      final contentHeight = (viewportConstraints.maxHeight - 40)
                          .clamp(0.0, double.infinity);
                      return SingleChildScrollView(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minHeight: contentHeight),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: maxWidth),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (allowBack)
                                    Align(
                                      alignment:
                                          AlignmentDirectional.centerStart,
                                      child: IconButton(
                                        tooltip: 'رجوع',
                                        onPressed:
                                            onBack ??
                                            () => Navigator.of(
                                              context,
                                            ).maybePop(),
                                        icon: const Icon(
                                          CupertinoIcons.chevron_forward,
                                        ),
                                        color: Colors.white,
                                        style: IconButton.styleFrom(
                                          backgroundColor: Colors.white
                                              .withValues(alpha: 0.09),
                                        ),
                                      ),
                                    )
                                  else
                                    const SizedBox(height: 8),
                                  const SizedBox(height: 8),
                                  Semantics(
                                    image: true,
                                    label: 'شعار MJTV',
                                    child: Image.asset(
                                      'assets/images/icon.png',
                                      width: 78,
                                      height: 78,
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(28),
                                    child: Container(
                                      width: double.infinity,
                                      decoration: const BoxDecoration(
                                        color: _panel,
                                        borderRadius: BorderRadius.vertical(
                                          top: Radius.circular(28),
                                          bottom: Radius.circular(28),
                                        ),
                                      ),
                                      padding: const EdgeInsets.fromLTRB(
                                        24,
                                        26,
                                        24,
                                        24,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Text(
                                            title,
                                            textAlign: TextAlign.start,
                                            style: const TextStyle(
                                              color: _ink,
                                              fontFamily: 'ThmanyahSans',
                                              fontSize: 24,
                                              fontWeight: FontWeight.w700,
                                              height: 1.2,
                                            ),
                                          ),
                                          const SizedBox(height: 5),
                                          Text(
                                            subtitle,
                                            textAlign: TextAlign.start,
                                            style: const TextStyle(
                                              color: _mutedInk,
                                              fontFamily: 'ThmanyahSans',
                                              fontSize: 13,
                                              height: 1.45,
                                            ),
                                          ),
                                          const SizedBox(height: 22),
                                          child,
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class AuthTextField extends StatefulWidget {
  const AuthTextField({
    super.key,
    required this.controller,
    required this.placeholder,
    required this.icon,
    this.keyboardType,
    this.obscureText = false,
    this.suffix,
    this.textDirection = TextDirection.rtl,
    this.textInputAction = TextInputAction.next,
    this.autofillHints,
  });

  final TextEditingController controller;
  final String placeholder;
  final IconData icon;
  final TextInputType? keyboardType;
  final bool obscureText;
  final Widget? suffix;
  final TextDirection textDirection;
  final TextInputAction textInputAction;
  final Iterable<String>? autofillHints;

  @override
  State<AuthTextField> createState() => _AuthTextFieldState();
}

class _AuthTextFieldState extends State<AuthTextField> {
  final FocusNode _focusNode = FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_handleFocus);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocus);
    _focusNode.dispose();
    super.dispose();
  }

  void _handleFocus() => setState(() => _focused = _focusNode.hasFocus);

  @override
  Widget build(BuildContext context) {
    const ink = AppColors.textPrimary;
    const muted = AppColors.textSecondary;
    const fieldFill = AppColors.surfaceElevated;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      decoration: BoxDecoration(
        color: fieldFill,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: _focused ? AppColors.primary : AppColors.border,
          width: _focused ? 1.5 : 1,
        ),
      ),
      child: TextField(
        controller: widget.controller,
        focusNode: _focusNode,
        keyboardType: widget.keyboardType,
        obscureText: widget.obscureText,
        textDirection: widget.textDirection,
        textInputAction: widget.textInputAction,
        autofillHints: widget.autofillHints,
        style: const TextStyle(
          color: ink,
          fontFamily: 'ThmanyahSans',
          fontSize: 15,
        ),
        cursorColor: AppColors.primary,
        decoration: InputDecoration(
          hintText: widget.placeholder,
          hintStyle: const TextStyle(
            color: muted,
            fontFamily: 'ThmanyahSans',
            fontSize: 14,
          ),
          prefixIcon: Icon(widget.icon, color: muted, size: 19),
          suffixIcon: widget.suffix,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 15,
          ),
          isDense: true,
        ),
      ),
    );
  }
}

class AuthPrimaryButton extends StatelessWidget {
  const AuthPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !busy;
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: enabled
              ? const LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [AppColors.primary, AppColors.primaryMuted],
                )
              : const LinearGradient(
                  colors: [AppColors.surfaceElevated, AppColors.border],
                ),
          borderRadius: BorderRadius.circular(999),
          boxShadow: enabled
              ? const [
                  BoxShadow(
                    color: Color(0x22000000),
                    blurRadius: 14,
                    offset: Offset(0, 6),
                  ),
                ]
              : const [],
        ),
        child: ElevatedButton(
          onPressed: enabled ? onPressed : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.transparent,
            disabledBackgroundColor: Colors.transparent,
            foregroundColor: enabled ? Colors.black : Colors.white70,
            disabledForegroundColor: Colors.white70,
            shadowColor: Colors.transparent,
            shape: const StadiumBorder(),
          ),
          child: busy
              ? SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: enabled ? Colors.black : Colors.white,
                  ),
                )
              : Text(
                  label,
                  style: TextStyle(
                    color: enabled ? Colors.black : Colors.white70,
                    fontFamily: 'ThmanyahSans',
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
        ),
      ),
    );
  }
}

class _GlowOrb extends StatelessWidget {
  const _GlowOrb({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: color, blurRadius: size * 0.55)],
      ),
    ),
  );
}
