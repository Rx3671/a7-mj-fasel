import 'package:flutter/material.dart';

import 'package:fasel_plus/core/extensions/layout_extension.dart';

/// Centres page content in a readable column on tablets and desktops.
///
/// A phone keeps the full width. Wider screens used to stretch phone layouts edge
/// to edge, which made rows and text lines unreadably long on a tablet.
///
/// [child] must **not** be a `Positioned`. A `Positioned` only accepts
/// `StackParentData`, so mounting one under this column's `Center` throws
/// "Incorrect use of ParentDataWidget" and takes the whole screen down. Constrain
/// the content inside the `Positioned` instead.
class ContentColumn extends StatelessWidget {
  const ContentColumn({super.key, required this.child, this.maxWidth});

  final Widget child;

  /// Overrides [ResponsiveLayout.maxContentWidth] for narrow content, such as a
  /// settings list that should never exceed a comfortable line length.
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    if (context.isPhone) return child;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth ?? context.maxContentWidth,
        ),
        child: child,
      ),
    );
  }
}
