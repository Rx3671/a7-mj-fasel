import 'dart:async';
import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

enum NotificationType { success, error, info, warning }

class TopNotification {
  static OverlayEntry? _activeEntry;

  static void show(
    BuildContext context, {
    required String message,
    NotificationType type = NotificationType.info,
    String? title,
    VoidCallback? onAction,
    String? actionLabel,
  }) {
    _activeEntry?.remove();
    _activeEntry = null;

    final overlay = Overlay.of(context);

    _activeEntry = OverlayEntry(
      builder: (context) => _TopNotificationWidget(
        message: message,
        type: type,
        title: title,
        onAction: onAction,
        actionLabel: actionLabel,
        onDismiss: () {
          _activeEntry?.remove();
          _activeEntry = null;
        },
      ),
    );

    overlay.insert(_activeEntry!);
  }
}

class _TopNotificationWidget extends StatefulWidget {
  final String message;
  final NotificationType type;
  final String? title;
  final VoidCallback onDismiss;
  final VoidCallback? onAction;
  final String? actionLabel;

  const _TopNotificationWidget({
    required this.message,
    required this.type,
    this.title,
    required this.onDismiss,
    this.onAction,
    this.actionLabel,
  });

  @override
  State<_TopNotificationWidget> createState() => _TopNotificationWidgetState();
}

class _TopNotificationWidgetState extends State<_TopNotificationWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _animController;
  late Animation<Offset> _slideAnimation;
  Timer? _autoDismissTimer;

  @override
  void initState() {
    super.initState();

    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );

    _slideAnimation =
        Tween<Offset>(begin: const Offset(0, -1.0), end: Offset.zero).animate(
          CurvedAnimation(parent: _animController, curve: Curves.easeOutCubic),
        );

    // Entry animation
    _animController.forward();

    // Auto dismiss after 3 seconds
    _autoDismissTimer = Timer(const Duration(seconds: 3), _dismiss);
  }

  void _dismiss() {
    if (mounted) {
      _animController.reverse().then((_) {
        if (mounted) {
          widget.onDismiss();
        }
      });
    }
  }

  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    _animController.dispose();
    super.dispose();
  }

  Color _getAccentColor() {
    switch (widget.type) {
      case NotificationType.success:
        return Colors.greenAccent;
      case NotificationType.error:
        return Colors.redAccent;
      case NotificationType.warning:
        return Colors.orangeAccent;
      case NotificationType.info:
        return Colors.blueAccent;
    }
  }

  IconData _getIconData() {
    switch (widget.type) {
      case NotificationType.success:
        return CupertinoIcons.check_mark_circled_solid;
      case NotificationType.error:
        return CupertinoIcons.xmark_circle_fill;
      case NotificationType.warning:
        return CupertinoIcons.exclamationmark_triangle_fill;
      case NotificationType.info:
        return CupertinoIcons.info_circle_fill;
    }
  }

  @override
  Widget build(BuildContext context) {
    final safeAreaTop = MediaQuery.of(context).padding.top;
    final accentColor = _getAccentColor();

    return Positioned(
      top: safeAreaTop + 8,
      left: 0,
      right: 0,
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 380),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Material(
            color: Colors.transparent,
            child: SlideTransition(
              position: _slideAnimation,
              child: GestureDetector(
                onVerticalDragUpdate: (details) {
                  if (details.primaryDelta != null &&
                      details.primaryDelta! < -2) {
                    // User swiped up
                    _autoDismissTimer?.cancel();
                    _dismiss();
                  }
                },
                onTap: () {
                  _autoDismissTimer?.cancel();
                  _dismiss();
                },
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 12.0, sigmaY: 12.0),
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1C1C1E).withValues(alpha: 0.94),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.08),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: accentColor.withValues(alpha: 0.14),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                _getIconData(),
                                color: accentColor,
                                size: 16,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (widget.title != null) ...[
                                    Text(
                                      widget.title!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                        height: 1.25,
                                        fontFamily: 'ThmanyahSans',
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                  ],
                                  Text(
                                    widget.message,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.85),
                                      fontSize: 12.5,
                                      height: 1.35,
                                      fontWeight: widget.title != null
                                          ? FontWeight.w400
                                          : FontWeight.w500,
                                      fontFamily: 'ThmanyahSans',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (widget.onAction != null &&
                                widget.actionLabel != null) ...[
                              const SizedBox(width: 6),
                              TextButton(
                                onPressed: () {
                                  _autoDismissTimer?.cancel();
                                  _dismiss();
                                  widget.onAction!();
                                },
                                style: TextButton.styleFrom(
                                  backgroundColor: accentColor.withValues(
                                    alpha: 0.18,
                                  ),
                                  foregroundColor: accentColor,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: Text(
                                  widget.actionLabel!,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                    fontFamily: 'ThmanyahSans',
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
