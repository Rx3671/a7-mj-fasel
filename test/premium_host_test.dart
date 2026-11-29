import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';

void main() {
  group('MirrorStreamService.withPremiumHost', () {
    test('upgrades the master playlist host', () {
      const src = 'https://master.c.scdns.io/stream/v2/tok/1795990637/normal/0/'
          '51.2/yes/play/web112912x.faselhdx.one/master.m3u8';
      final out = MirrorStreamService.withPremiumHost(src);
      expect(out, contains('//master-premium.c.scdns.io/'));
      expect(out, isNot(contains('//master.c.scdns.io/')));
      // The rest of the signed path is untouched.
      expect(out.split('/stream/').last, src.split('/stream/').last);
    });

    test('is idempotent', () {
      const src = 'https://master.c.scdns.io/x/master.m3u8';
      final once = MirrorStreamService.withPremiumHost(src);
      expect(MirrorStreamService.withPremiumHost(once), once);
    });

    test('leaves other CDN hosts alone', () {
      // Segments live on r467 hosts, which have no premium edge.
      const seg = 'https://r467--3xa1wlsd.c.scdns.io/stream/v1/hls/tok/1795990749/'
          'web112912x.faselhdx.one/all/1/yes/SA/0/02-02/1/play/1080/index.m3u8';
      expect(MirrorStreamService.withPremiumHost(seg), seg);
    });

    test('handles empty input', () {
      expect(MirrorStreamService.withPremiumHost(''), '');
    });
  });
}
