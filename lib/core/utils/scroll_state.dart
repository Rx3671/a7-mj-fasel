import 'package:flutter/scheduler.dart';

/// Runs [apply] in a phase where calling `setState` is legal.
///
/// A `ScrollStartNotification` is dispatched from inside the viewport's layout
/// (`applyNewDimensions` → `beginActivity` → `dispatchScrollStartNotification`).
/// Calling `setState` from that listener schedules a build during the frame that
/// is already being laid out, and Flutter rejects it with
///
///     Build scheduled during frame.
///
/// Deferring just that notification to the next frame keeps the tree legal while
/// ordinary scroll updates — which arrive outside layout — still apply at once.
void runOutsideLayout(VoidCallback apply) {
  final phase = SchedulerBinding.instance.schedulerPhase;
  if (phase == SchedulerPhase.persistentCallbacks ||
      phase == SchedulerPhase.midFrameMicrotasks) {
    SchedulerBinding.instance.addPostFrameCallback((_) => apply());
  } else {
    apply();
  }
}
