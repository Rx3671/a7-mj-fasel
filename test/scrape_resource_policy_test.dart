import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/services/hidden_webview/scrape_resource_policy.dart';

void main() {
  group('ScrapeResourcePolicy', () {
    test('blocks visual destinations even with extensionless URLs', () {
      expect(
        ScrapeResourcePolicy.shouldBlockWindowsRequest(
          'https://cdn.example/asset?id=1',
          headers: const {'Sec-Fetch-Dest': 'image'},
        ),
        isTrue,
      );
      expect(
        ScrapeResourcePolicy.shouldBlockWindowsRequest(
          'https://cdn.example/styles',
          headers: const {'sec-fetch-dest': 'style'},
        ),
        isTrue,
      );
      expect(
        ScrapeResourcePolicy.shouldBlockWindowsRequest(
          'https://cdn.example/media?id=2',
          headers: const {'Sec-Fetch-Dest': 'video'},
        ),
        isTrue,
      );
    });

    test('blocks known asset extensions as a fallback', () {
      for (final url in [
        'https://cdn.example/app.css?v=4',
        'https://cdn.example/poster.webp',
        'https://cdn.example/font.woff2',
        'https://cdn.example/stream/segment.ts?sig=abc',
        'https://cdn.example/playlist.m3u8?sig=abc',
      ]) {
        expect(ScrapeResourcePolicy.shouldBlockWindowsRequest(url), isTrue);
      }
    });

    test('keeps HTML documents, scripts, and player API requests', () {
      expect(
        ScrapeResourcePolicy.shouldBlockWindowsRequest(
          'https://site.example/person/59558',
          headers: const {
            'Accept': 'text/html,application/xhtml+xml,image/avif,*/*;q=0.8',
            'Sec-Fetch-Dest': 'document',
          },
        ),
        isFalse,
      );
      expect(
        ScrapeResourcePolicy.shouldBlockWindowsRequest(
          'https://site.example/assets/player.js',
          headers: const {'Sec-Fetch-Dest': 'script'},
        ),
        isFalse,
      );
      expect(
        ScrapeResourcePolicy.shouldBlockWindowsRequest(
          'https://site.example/api/player-state',
          headers: const {'Accept': '*/*', 'Sec-Fetch-Dest': 'empty'},
        ),
        isFalse,
      );
    });
  });
}
