import 'package:fasel_plus/core/models/watch_progress_snapshot.dart';
import 'package:fasel_plus/services/watchlist_service.dart';

/// Compatibility adapter for player call sites that predate account-owned
/// playback storage.
///
/// Viewer progress is persisted by ResumeStore and mirrored by CloudAccount.
/// Sending it through WatchlistService would write the viewer's private history
/// into the shared FixedAccount transport profile, so this adapter intentionally
/// performs no website writes or duplicate local saves.
class WatchProgressManager {
  static final WatchProgressManager _instance =
      WatchProgressManager._internal();
  factory WatchProgressManager() => _instance;
  WatchProgressManager._internal();

  /// Retained for source compatibility; the transport service is not used.
  void init(WatchlistService _) {}

  /// ResumeStore is the local durable source of truth; this legacy hook must
  /// not create an unscoped duplicate record.
  void saveLocally(WatchProgressSnapshot _) {}

  /// Legacy name retained for player call sites. No network request is sent.
  /// Returns false because the snapshot was not uploaded; the account-owned
  /// ResumeStore/CloudAccount pipeline remains responsible for persistence.
  Future<bool> sendToServer(WatchProgressSnapshot _) async => false;

  /// Compatibility no-op: no transport-side queue is maintained anymore.
  Future<void> flushPending() async {}
}
