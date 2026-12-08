import 'package:flutter_test/flutter_test.dart';

import 'package:fasel_plus/core/models/watch_progress_snapshot.dart';
import 'package:fasel_plus/services/watch_progress_manager.dart';
import 'package:fasel_plus/services/watchlist_service.dart';

class _CountingWatchlistService extends WatchlistService {
  int progressWrites = 0;

  @override
  Future<bool> saveWatchProgress({
    required String action,
    required String title,
    required String type,
    required String section,
    String? season,
    required String episode,
    required String playback,
    required double position,
    required int percent,
  }) async {
    progressWrites++;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'legacy player adapter never writes viewer history to transport account',
    () async {
      final service = _CountingWatchlistService();
      final manager = WatchProgressManager();
      manager.init(service);

      final snapshot = WatchProgressSnapshot(
        key: 'title-1',
        playbackId: 'playback-1',
        titleId: 'title-1',
        type: 'movie',
        section: 'movies',
        episode: '',
        position: 360,
        percent: 10,
        updatedAt: 1,
      );

      expect(await manager.sendToServer(snapshot), isFalse);
      manager.saveLocally(snapshot);
      await manager.flushPending();

      expect(service.progressWrites, 0);
    },
  );
}
