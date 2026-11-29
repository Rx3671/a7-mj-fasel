import 'package:flutter/foundation.dart';

/// Development flags that the running app can toggle.
///
/// Kept out of `main.dart` so any screen can read or flip them without
/// importing the entry point.

/// Controls the on-device preview frame (`device_preview`).
///
/// Enabled on purpose during development so the UI can be checked in an
/// iPhone-shaped frame. `main.dart` listens to this notifier and rebuilds the
/// preview wrapper; remove this flag and its listener once development ends.
final ValueNotifier<bool> useDevicePreviewNotifier = ValueNotifier<bool>(true);
