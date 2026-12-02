import 'package:fasel_plus/features/player/playback_recovery.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('premium master inside extraction', () {
    test('swaps the master host and keeps the official URL as fallback', () {
      const official =
          'https://master.c.scdns.io/stream/v2/sign/1796/normal/0/1.2.3.4/yes/'
          'hash/site/master.m3u8';
      final qualities = MirrorStreamService.withPremiumMaster({
        'auto': official,
        '1080p':
            'https://r467.example/stream/v1/hls/x/160_hd1080b_playlist.m3u8',
      });
      expect(
        qualities['auto'],
        official.replaceFirst(
          '//master.c.scdns.io/',
          '//master-premium.c.scdns.io/',
        ),
      );
      // Fallback sits directly after auto: the player tries it before variants.
      expect(qualities.keys.toList(), [
        'auto',
        MirrorStreamService.officialMasterKey,
        '1080p',
      ]);
      expect(qualities[MirrorStreamService.officialMasterKey], official);
    });

    test('leaves non-master and already-premium streams untouched', () {
      final variant = {
        '720p': 'https://r467.example/stream/v1/hls/y/155_hd720b_playlist.m3u8',
      };
      expect(MirrorStreamService.withPremiumMaster(variant), variant);

      final alreadyPremium = {
        'auto':
            'https://master-premium.c.scdns.io/stream/v2/sign/1796/x/master.m3u8',
      };
      expect(
        MirrorStreamService.withPremiumMaster(alreadyPremium),
        alreadyPremium,
      );
    });

    test('a map without auto/master is not invented', () {
      const qualities = {
        '360p': 'https://cdn.example/a/140_sd360b_playlist.m3u8',
      };
      expect(MirrorStreamService.withPremiumMaster(qualities), qualities);
    });
  });

  group('expired player token', () {
    test('recognises the short Token Expired body', () {
      expect(
        MirrorStreamService.looksLikeExpiredTokenPage('Token Expired!'),
        isTrue,
      );
      expect(
        MirrorStreamService.looksLikeExpiredTokenPage(
          '<html><title>Token Expired</title></html>',
        ),
        isTrue,
      );
    });

    test('a real player or wait page is not an expired token', () {
      expect(
        MirrorStreamService.looksLikeExpiredTokenPage(
          '<html><head><title>مشاهدة</title></head><body>'
          '<script>var a="x";</script>${'x' * 500}</body></html>',
        ),
        isFalse,
      );
      expect(
        MirrorStreamService.looksLikeExpiredTokenPage(
          '<html><head><title>لحظة…</title></head><body></body></html>',
        ),
        isFalse,
      );
    });
  });

  test('fallback walk goes premium master → official master → variants', () {
    final recovery = PlaybackRecovery();
    final generation = recovery.startLoad();
    final qualities = MirrorStreamService.withPremiumMaster({
      'auto': 'https://master.c.scdns.io/stream/v2/a/master.m3u8',
      '1080p': 'https://cdn.example/160_hd1080b_playlist.m3u8',
      '720p': 'https://cdn.example/155_hd720b_playlist.m3u8',
    });
    final premium = qualities['auto']!;
    recovery.recordAttempt(premium, generation);
    final first = recovery.nextUntriedQuality(qualities, generation);
    expect(first?.key, MirrorStreamService.officialMasterKey);
    recovery.recordAttempt(first!.value, generation);
    final second = recovery.nextUntriedQuality(qualities, generation);
    expect(second?.key, '1080p');
  });
}
