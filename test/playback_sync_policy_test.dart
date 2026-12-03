import 'package:flutter_test/flutter_test.dart';

import 'package:fasel_plus/services/playback_sync_policy.dart';

void main() {
  group('watched floor', () {
    test('is five minutes', () {
      expect(PlaybackSyncPolicy.watchedFloor, const Duration(minutes: 5));
    });

    test('a position below five minutes is not queued for the cloud', () {
      expect(
        PlaybackSyncPolicy.shouldQueueProgress(
          const Duration(minutes: 5).inMilliseconds - 1,
        ),
        isFalse,
      );
    });

    test('five minutes exactly is queued', () {
      expect(
        PlaybackSyncPolicy.shouldQueueProgress(
          const Duration(minutes: 5).inMilliseconds,
        ),
        isTrue,
      );
    });
  });

  group('wait before a cloud write', () {
    test('a normal write waits out the sixty second gap', () {
      expect(
        PlaybackSyncPolicy.waitBeforeWrite(
          sinceLastWrite: const Duration(seconds: 10),
          forced: false,
        ),
        const Duration(seconds: 50),
      );
    });

    test('a normal write proceeds once the gap passed', () {
      expect(
        PlaybackSyncPolicy.waitBeforeWrite(
          sinceLastWrite: const Duration(seconds: 60),
          forced: false,
        ),
        isNull,
      );
    });

    test('a forced write only folds events within twenty seconds', () {
      expect(
        PlaybackSyncPolicy.waitBeforeWrite(
          sinceLastWrite: const Duration(seconds: 5),
          forced: true,
        ),
        const Duration(seconds: 15),
      );
      expect(
        PlaybackSyncPolicy.waitBeforeWrite(
          sinceLastWrite: const Duration(seconds: 20),
          forced: true,
        ),
        isNull,
      );
    });
  });

  test('long continuous playback checkpoints every ten minutes', () {
    expect(PlaybackSyncPolicy.checkpoint, const Duration(minutes: 10));
  });
}
