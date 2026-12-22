import 'dart:io';

import 'package:fasel_plus/services/mirror_quality_extractor.dart';
import 'package:flutter_test/flutter_test.dart';

/// Golden pages captured from the real mirror host. They pin down both player
/// builds the host serves:
///
/// * `mirror_player_ep1.html` — string-array obfuscated JWPlayer assembly where
///   the leading `<button` text is a plain literal (this is the shape the
///   operator's episode-1 page had).
/// * a second shape exists in production where the tag text is itself decoded;
///   the extractor folds concatenation chains instead of scanning for
///   `<button`, which is why it works for both.
void main() {
  String readFixture(String name) =>
      File('test/fixtures/$name').readAsStringSync();

  group('MirrorQualityExtractor', () {
    test('recovers every quality button from the captured player page', () {
      final map = MirrorQualityExtractor.parse(
        readFixture('mirror_player_ep1.html'),
      ).qualities;

      expect(
        map.keys.toList(),
        ['auto', '1080p', '720p', '360p'],
        reason: 'qualities must be ordered auto → 1080p → 720p → 360p',
      );

      // Values are stable for the captured page: the CDN token is a time-based
      // stamp baked into the HTML, so they can be asserted exactly.
      const expected = {
        'auto':
            'https://master.c.scdns.io/stream/v2/_3Lk3e1trqyeJOcak9mrOg/1795472851/normal/0/188.54.132.187/yes/9a837d2fd2b24e9726b7508da9d704ce/web112312x.faselhdx.one/master.m3u8',
        '1080p':
            'https://r467--1pqdyczv.c.scdns.io/stream/v1/hls/26iIEqsCFUVvA75Vrgb64Q/1795472851/web112312x.faselhdx.one/all/188.54.132.187/yes/SA/0/01-02/2/9a837d2fd2b24e9726b7508da9d704ce/160_hd1080b_playlist.m3u8',
        '720p':
            'https://r467--1pqdyczv.c.scdns.io/stream/v1/hls/IcqiGeXY3h2K8vNsyfgA_A/1795472851/web112312x.faselhdx.one/all/188.54.132.187/yes/SA/0/01-02/2/9a837d2fd2b24e9726b7508da9d704ce/155_hd720b_playlist.m3u8',
        '360p':
            'https://r467--1pqdyczv.c.scdns.io/stream/v1/hls/8sZxaqsNYVStnnrzedQotA/1795472851/web112312x.faselhdx.one/all/188.54.132.187/yes/SA/0/01-02/2/9a837d2fd2b24e9726b7508da9d704ce/140_sd360b_playlist.m3u8',
      };
      expect(map, expected);
    });

    test('returns empty map (no throw) for a page without a player', () {
      final map = MirrorQualityExtractor.parse(
        readFixture('mirror_search_melania.html'),
      );
      expect(map, isEmpty);
    });

    test('labels CDN filenames and master playlists', () {
      final map = MirrorQualityExtractor.parse(
        '<script>var a = "https://x/y/160_hd1080b_playlist.m3u8";'
        'var b = "https://x/y/155_hd720b_playlist.m3u8";'
        'var c = "https://x/y/master.m3u8";</script>',
      ).qualities;
      expect(map.keys.toList(), ['auto', '1080p', '720p']);
      expect(MirrorQualityExtractor.parse('<main>empty</main>').diagnostic, isNull);
      expect(map['auto'], contains('master.m3u8'));
    });
  });
}
