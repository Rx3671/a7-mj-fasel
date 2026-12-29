import 'package:flutter/material.dart';

/// How the video stream is mapped onto the player surface.
///
/// The stream keeps its own frame (usually 16:9 with letterboxing) in
/// [original]; the other modes are opt-in through the button next to the lock.
enum VideoFitMode { original, cover, stretch }

extension VideoFitModeX on VideoFitMode {
  VideoFitMode get next => switch (this) {
    VideoFitMode.original => VideoFitMode.cover,
    VideoFitMode.cover => VideoFitMode.stretch,
    VideoFitMode.stretch => VideoFitMode.original,
  };

  String get label => switch (this) {
    VideoFitMode.original => 'الأبعاد الأصلية',
    VideoFitMode.cover => 'ملء الشاشة',
    VideoFitMode.stretch => 'تمديد الصورة',
  };

  IconData get icon => switch (this) {
    VideoFitMode.original => Icons.aspect_ratio,
    VideoFitMode.cover => Icons.zoom_out_map,
    VideoFitMode.stretch => Icons.open_in_full,
  };
}

/// Places [child] inside the player using [mode].
///
/// `VideoPlayer` has no intrinsic size: without a frame it is stretched to the
/// whole surface, which distorted every episode. The default therefore keeps the
/// stream's own aspect ratio and only the explicit modes crop or stretch it.
class VideoFitFrame extends StatelessWidget {
  const VideoFitFrame({
    super.key,
    required this.mode,
    required this.aspectRatio,
    required this.child,
  });

  final VideoFitMode mode;
  final double aspectRatio;
  final Widget child;

  double get _safeAspectRatio =>
      aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 16 / 9;

  @override
  Widget build(BuildContext context) {
    switch (mode) {
      case VideoFitMode.original:
        return Center(
          child: AspectRatio(aspectRatio: _safeAspectRatio, child: child),
        );
      case VideoFitMode.cover:
        return SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: _safeAspectRatio * 1000,
              height: 1000,
              child: child,
            ),
          ),
        );
      case VideoFitMode.stretch:
        return SizedBox.expand(child: child);
    }
  }
}
