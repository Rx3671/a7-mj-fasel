/// Tuning rules for moving playback time from the device to `users/{uid}`.
///
/// The app saves the position locally every few seconds, but every cloud write
/// costs a Firestore document write **and** a document read (the merge is a
/// transaction, so the remote copy is read first). A write per minute of
/// playback — the old behaviour — emptied the free tier quickly while buying
/// nothing: the local record already had the exact time.
///
/// The rules below keep the cloud copy accurate where it matters:
///
/// * nothing is uploaded before [watchedFloor], because the first minutes are
///   not worth a cross-device record and are the ones a viewer rewinds most,
/// * from then on the upload happens when playback *stops* (pause, leaving the
///   player, backgrounding, the end of the episode) instead of on a timer,
/// * a very long continuous play still refreshes the cloud copy every
///   [checkpoint], so a process kill or a dead battery never leaves another
///   device far behind,
/// * two events that land seconds apart fold into one write ([forcedFloor]).
///
/// Local saving stays frequent (the player writes the position about every
/// 15 s and on every event), so nothing is ever lost on this device.
class PlaybackSyncPolicy {
  const PlaybackSyncPolicy._();

  /// The first cloud record is only made after this much of the title was
  /// actually watched.
  static const Duration watchedFloor = Duration(minutes: 5);

  /// Long continuous playback uploads a safety checkpoint this often.
  static const Duration checkpoint = Duration(minutes: 10);

  /// Normal (coalesced) cloud writes are spaced this far apart.
  static const Duration minGap = Duration(seconds: 60);

  /// Forced writes — leaving the player or the app — still fold together when
  /// they land within this window, so pause-then-exit is a single write.
  static const Duration forcedFloor = Duration(seconds: 20);

  /// Whether [positionMs] is far enough into the title to be worth a cloud
  /// record. Removal markers (position 0) are handled separately: they are
  /// explicit user actions and always allowed.
  static bool shouldQueueProgress(int positionMs) =>
      positionMs >= watchedFloor.inMilliseconds;

  /// How long to wait before a cloud write is worth starting, or `null` when it
  /// may start now.
  ///
  /// [sinceLastWrite] is the time since the last *successful* cloud write.
  static Duration? waitBeforeWrite({
    required Duration sinceLastWrite,
    required bool forced,
  }) {
    final floor = forced ? forcedFloor : minGap;
    if (sinceLastWrite >= floor) return null;
    return floor - sinceLastWrite;
  }
}
