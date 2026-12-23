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
      final result = MirrorQualityExtractor.parse(
        readFixture('mirror_player_ep1.html'),
      );
      final map = result.qualities;

      expect(
        map.keys.toList(),
        ['auto', '1080p', '720p', '360p'],
        reason:
            'qualities must be ordered auto → 1080p → 720p → 360p; '
            'diagnostic: ${result.diagnostic}',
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
      expect(map.qualities, isEmpty);
    });

    test('labels CDN filenames and master playlists', () {
      final map = MirrorQualityExtractor.parse(
        '<script>var a = "https://x/y/160_hd1080b_playlist.m3u8";'
        'var b = "https://x/y/155_hd720b_playlist.m3u8";'
        'var c = "https://x/y/master.m3u8";</script>',
      ).qualities;
      expect(map.keys.toList(), ['auto', '1080p', '720p']);
      expect(
        MirrorQualityExtractor.parse('<main>empty</main>').diagnostic,
        isNull,
      );
      expect(map['auto'], contains('master.m3u8'));
    });

    test('aggregates shapes and keeps the first duplicate label', () {
      final map = MirrorQualityExtractor.parse('''
        <button class="hd_btn" data-url="https://x/first/master.m3u8">auto</button>
        <button class="hd_btn" data-url="https://x/first/155_hd720b_playlist.m3u8">720p</button>
        <button class="hd_btn" data-url="https://x/second/155_hd720b_playlist.m3u8">720p</button>
        <script>var high = "https://x/160_hd1080b_playlist.m3u8";</script>
      ''').qualities;
      expect(map.keys.toList(), ['auto', '1080p', '720p']);
      expect(map['720p'], contains('/first/'));
    });

    test('keeps a generic playlist and resolves relative button URLs', () {
      final generic = MirrorQualityExtractor.parse(
        '<script>var file="https://x/video/index.m3u8?token=a%2Fb";</script>',
      ).qualities;
      expect(generic, {'auto': 'https://x/video/index.m3u8?token=a%2Fb'});

      final relative = MirrorQualityExtractor.parse(
        '<button class="hd_btn" data-url="../hls/master.m3u8?sig=x">auto</button>',
        baseUrl: Uri.parse('https://mirror.example/video/player'),
      ).qualities;
      expect(relative['auto'], 'https://mirror.example/hls/master.m3u8?sig=x');
    });

    test('retains multiple generic playlists in encounter order', () {
      final map = MirrorQualityExtractor.parse('''
        <script>
          var first = 'https://x/video/index.m3u8';
          var second = 'https://x/video/chunklist.m3u8';
        </script>
      ''').qualities;
      expect(map.keys.toList(), ['auto', 'unknown-1']);
      expect(map['auto'], contains('index.m3u8'));
      expect(map['unknown-1'], contains('chunklist.m3u8'));
    });

    test('rejects relative URLs without a base and non-http URLs', () {
      final map = MirrorQualityExtractor.parse('''
        <button class="hd_btn" data-url="../master.m3u8">auto</button>
        <button class="hd_btn" data-url="file:///tmp/155_hd720b_playlist.m3u8">720p</button>
        <button class="hd_btn" data-url="javascript:alert(1).m3u8">360p</button>
      ''').qualities;
      expect(map, isEmpty);
    });
  });
}
