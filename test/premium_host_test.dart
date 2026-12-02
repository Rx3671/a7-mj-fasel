import 'dart:io';

import 'package:fasel_plus/services/mirror_index_cache.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // `MirrorIndexCache` reads shared preferences, which needs the binding.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('premiumUrl', () {
    test('swaps only the CDN host of a minted signature', () {
      const signed =
          'https://master.c.scdns.io/stream/v2/0y0mIloGlehyz31v4aPSwg/1796116508/'
          'normal/0/128.234.237.40/yes/87cf6ffb5d2aa39f34560fba7fd9e209/'
          'web1210x.faselhdx.one/master.m3u8';
      final premium = MirrorStreamService.premiumUrl(signed);
      expect(
        premium,
        signed.replaceFirst('master.c.scdns.io', 'master-premium.c.scdns.io'),
      );
      // Everything after the host is untouched: path, signature, IP, expiry.
      expect(premium.split('/').sublist(3), signed.split('/').sublist(3));
    });

    test('leaves other hosts alone', () {
      const variant = 'https://r467--1pqdyczv.c.scdns.io/stream/v1/hls/x.m3u8';
      expect(MirrorStreamService.premiumUrl(variant), variant);
      expect(MirrorStreamService.premiumUrl(''), '');
    });

    test('re-applying keeps one prefix', () {
      const signed = 'https://master.c.scdns.io/stream/v2/a/master.m3u8';
      final once = MirrorStreamService.premiumUrl(signed);
      expect(MirrorStreamService.premiumUrl(once), once);
    });
  });

  final liveTitle = Platform.environment['MIRROR_LIVE_TITLE'];
  test(
    'resolves site-supplied quality URLs without requiring a premium host',
    () async {
      await MirrorIndexCache.instance.clear();
      final qualities = await MirrorStreamService().resolveQualities(
        title: liveTitle!,
        isSeries: false,
      );
      expect(
        qualities,
        isNotNull,
        reason: 'Live resolution failed; not a playback pass',
      );
      expect(qualities, isNotEmpty);
      for (final url in qualities!.values) {
        expect(Uri.parse(url).scheme, 'https');
        expect(Uri.parse(url).path, contains('.m3u8'));
      }
    },
    skip: liveTitle == null
        ? 'Set MIRROR_LIVE_TITLE for an explicit network test'
        : false,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
