import 'package:fasel_plus/services/mirror_http_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('mirrorDocumentHeaders', () {
    test('sends only the effective identity, never invented client hints', () {
      final headers = mirrorDocumentHeaders(
        userAgent: 'Safari/605.1.15 iOS',
        accept: 'text/html',
        cookie: 'cf_clearance=fixture',
      );
      expect(headers['User-Agent'], 'Safari/605.1.15 iOS');
      expect(headers['Cookie'], 'cf_clearance=fixture');
      expect(
        headers.keys.where((key) => key.toLowerCase().startsWith('sec-ch-ua')),
        isEmpty,
      );
      expect(headers.containsKey('sec-gpc'), isFalse);
    });

    test('omits an empty cookie', () {
      final headers = mirrorDocumentHeaders(
        userAgent: 'agent',
        accept: 'text/html',
        cookie: '',
      );
      expect(headers.containsKey('Cookie'), isFalse);
    });
  });

  group('mirrorChallengePage', () {
    test('recognises the final host wait page as blocked, not content', () {
      const wait = '''
        <html dir="rtl"><head><title>لحظة…</title></head>
        <body><p>يتم التحقق من أنك لست روبوتًا.</p></body></html>
      ''';
      expect(mirrorChallengePage(200, wait), isTrue);
      expect(mirrorChallengePage(403, wait), isTrue);
    });

    test('recognises Cloudflare challenge markers and empty 409', () {
      expect(
        mirrorChallengePage(
          403,
          '<html><body><div id="challenge-form"></div></body></html>',
        ),
        isTrue,
      );
      expect(mirrorChallengePage(409, '   '), isTrue);
    });

    test('a real content page is not a challenge', () {
      expect(
        mirrorChallengePage(
          200,
          '<html><head><title>مسلسل X</title></head>'
              '<body><div id="epAll"><a>الحلقة 1</a></div></body></html>',
        ),
        isFalse,
      );
    });
  });

  group('mirrorContentDocumentReady', () {
    final landing = '''
      <html><head>
        <link rel="canonical" href="https://web12218x.faselhdx.one" />
        <meta property="og:site_name" content="فاصل إعلاني" />
      </head><body>
        <a class="subpage-link" href="/movies">أفلام</a>
      </body></html>
    ''';

    test('accepts the final host landing page that carries no cards', () {
      expect(
        mirrorContentDocumentReady(
          Uri.parse('https://web12218x.faselhdx.one/'),
          landing,
        ),
        isTrue,
      );
    });

    test('rejects a gateway host, a wait document and a bare error page', () {
      expect(
        mirrorContentDocumentReady(Uri.parse('https://www.faselhd.cc/'), landing),
        isFalse,
      );
      expect(
        mirrorContentDocumentReady(
          Uri.parse('https://web12218x.faselhdx.one/?s=bad'),
          '<html><head><title>لحظة…</title></head><body></body></html>',
        ),
        isFalse,
      );
      expect(
        mirrorContentDocumentReady(
          Uri.parse('https://web12218x.faselhdx.one/'),
          '<html><body><p>403 Forbidden</p></body></html>',
        ),
        isFalse,
      );
    });

    test('accepts a content page with cards, seasons or the player', () {
      expect(
        mirrorContentDocumentReady(
          Uri.parse('https://web12218x.faselhdx.one/?s=bad'),
          '<html><body><div class="postDiv">card</div></body></html>',
        ),
        isTrue,
      );
      expect(
        mirrorContentDocumentReady(
          Uri.parse('https://web12218x.faselhdx.one/series/x'),
          '<html><body><div id="epAll"><a>الحلقة 1</a></div></body></html>',
        ),
        isTrue,
      );
    });
  });
}
