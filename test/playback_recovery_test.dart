import 'dart:async';

import 'package:fasel_plus/features/player/playback_recovery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PlaybackRecovery', () {
    test('allows one renewal attempt per load, including failed renewal', () {
      final recovery = PlaybackRecovery();
      final generation = recovery.startLoad();

      expect(recovery.tryBeginRenewal(generation), isTrue);
      expect(recovery.isRenewalInProgress, isTrue);
      expect(recovery.tryBeginRenewal(generation), isFalse);

      // Finishing a failed renewal must not make another renewal available.
      recovery.finishRenewal(generation);
      expect(recovery.isRenewalInProgress, isFalse);
      expect(recovery.tryBeginRenewal(generation), isFalse);
    });

    test('falls through unique URLs rather than cycling quality labels', () {
      final recovery = PlaybackRecovery();
      final generation = recovery.startLoad();
      const failedMaster = 'https://cdn.example/master.m3u8?sig=one';
      const failedVariant = 'https://cdn.example/720.m3u8?sig=one';
      const freshVariant = 'https://cdn.example/360.m3u8?sig=one';

      recovery.recordAttempt(failedMaster, generation);
      recovery.recordAttempt(failedVariant, generation);

      final qualities = <String, String>{
        'auto': failedMaster,
        '1080p': failedVariant,
        // A different label pointing to the same failed URL is not a fallback.
        '720p': failedVariant,
        '360p': freshVariant,
      };
      final next = recovery.nextUntriedQuality(qualities, generation);
      expect(next?.key, '360p');
      expect(next?.value, freshVariant);

      recovery.recordAttempt(freshVariant, generation);
      expect(recovery.nextUntriedQuality(qualities, generation), isNull);
    });

    test('new load invalidates stale recovery work and clears attempts', () {
      final recovery = PlaybackRecovery();
      final oldGeneration = recovery.startLoad();
      recovery.recordAttempt('https://cdn.example/a.m3u8', oldGeneration);
      expect(recovery.tryBeginRenewal(oldGeneration), isTrue);

      final generation = recovery.startLoad();
      expect(recovery.isCurrent(oldGeneration), isFalse);
      expect(recovery.tryBeginRenewal(oldGeneration), isFalse);
      expect(recovery.isRenewalInProgress, isFalse);
      expect(recovery.tryBeginRenewal(generation), isTrue);
      recovery.finishRenewal(oldGeneration);
      expect(recovery.isRenewalInProgress, isTrue);
      recovery.finishRenewal(generation);
      expect(recovery.isRenewalInProgress, isFalse);
      final freshQuality = recovery.nextUntriedQuality(const {
        'auto': 'https://cdn.example/a.m3u8',
      }, generation);
      expect(freshQuality?.key, 'auto');
      expect(freshQuality?.value, 'https://cdn.example/a.m3u8');
    });

    test('automatic retry budget survives internal reloads until progress', () {
      final recovery = PlaybackRecovery();
      recovery.startLoad();

      expect(recovery.tryScheduleAutomaticRetry(), isTrue);
      recovery.startLoad();
      expect(recovery.tryScheduleAutomaticRetry(), isTrue);
      recovery.startLoad();
      expect(recovery.tryScheduleAutomaticRetry(), isFalse);

      recovery.observePlaybackPosition(
        position: const Duration(seconds: 20),
        isPlaying: false,
        generation: recovery.generation,
      );
      expect(recovery.tryScheduleAutomaticRetry(), isFalse);
      recovery.observePlaybackPosition(
        position: const Duration(seconds: 20),
        isPlaying: true,
        generation: recovery.generation,
      );
      expect(recovery.tryScheduleAutomaticRetry(), isFalse);
      recovery.observePlaybackPosition(
        position: const Duration(seconds: 21),
        isPlaying: true,
        generation: recovery.generation,
      );
      expect(recovery.tryScheduleAutomaticRetry(), isTrue);
    });

    testWidgets(
      'operation timeout completes while the platform future is pending',
      (tester) async {
        final recovery = PlaybackRecovery();
        final platformOperation = Completer<void>();
        Object? failure;
        recovery
            .withTimeout(platformOperation.future, const Duration(seconds: 2))
            .then<void>(
              (_) {},
              onError: (Object error) {
                failure = error;
              },
            );

        await tester.pump(const Duration(seconds: 2));
        await tester.idle();

        expect(failure, isA<TimeoutException>());
        expect(platformOperation.isCompleted, isFalse);
      },
    );

    test('buffering stall receives one grace window then becomes terminal', () {
      final recovery = PlaybackRecovery();
      final generation = recovery.startLoad();

      expect(
        recovery.shouldExtendBufferingStall(
          position: Duration.zero,
          isBuffering: true,
          generation: generation,
        ),
        isTrue,
      );
      expect(
        recovery.shouldExtendBufferingStall(
          position: Duration.zero,
          isBuffering: true,
          generation: generation,
        ),
        isFalse,
      );
      expect(
        recovery.shouldExtendBufferingStall(
          position: const Duration(seconds: 1),
          isBuffering: true,
          generation: generation,
        ),
        isFalse,
      );

      // Once playback has progressed, a later rebuffer gets a fresh grace.
      expect(
        recovery.shouldExtendBufferingStall(
          position: const Duration(seconds: 1),
          isBuffering: true,
          generation: generation,
        ),
        isFalse,
      );
      expect(
        recovery.shouldExtendBufferingStall(
          position: Duration.zero,
          isBuffering: true,
          generation: generation,
        ),
        isTrue,
      );
    });
  });
}
