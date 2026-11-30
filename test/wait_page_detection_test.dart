import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';

void main() {
  group('MirrorStreamService.looksLikeWaitPage', () {
    test('detects the host wait page by its Arabic title', () {
      // The shape observed in production: short page, title "لحظة…".
      final wait = '<html><head><title>لحظة…</title></head><body>'
          '${'x' * 45000}</body></html>';
      expect(MirrorStreamService.looksLikeWaitPage(wait), isTrue);
    });

    test('detects Cloudflare-style titles', () {
      for (final title in [
        'Just a moment...',
        'Checking your browser before accessing',
        'Attention Required! | Cloudflare',
        'جاري التحقق',
      ]) {
        final html = '<html><head><title>$title</title></head><body>'
            '${'y' * 45000}</body></html>';
        expect(
          MirrorStreamService.looksLikeWaitPage(html),
          isTrue,
          reason: 'title should be treated as a wait page: $title',
        );
      }
    });

    test('accepts a real player page', () {
      final real = '<html><head><title>FaselHD Player</title></head><body>'
          '${'z' * 97000}</body></html>';
      expect(MirrorStreamService.looksLikeWaitPage(real), isFalse);
    });

    test('accepts a real episode page', () {
      final real = '<html><head><title>مسلسل X الموسم السادس - الحلقة 3 - '
          'فاصل إعلاني</title></head><body>${'z' * 100000}</body></html>';
      expect(MirrorStreamService.looksLikeWaitPage(real), isFalse);
    });

    test('treats empty and tiny untitled bodies as unusable', () {
      expect(MirrorStreamService.looksLikeWaitPage(''), isTrue);
      expect(
        MirrorStreamService.looksLikeWaitPage('<html><body>short</body></html>'),
        isTrue,
      );
    });
  });
}
