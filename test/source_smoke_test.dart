import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:fasel_plus/services/base_service.dart';

/// Opt-in, read-only availability check against the configured public source.
/// This performs one ordinary HTTPS GET to the source homepage; it does not
/// authenticate, follow challenge flows, or enumerate/scrape catalogue content.
///
/// Run with:
/// flutter test --no-pub --dart-define=SOURCE_SMOKE=true test/source_smoke_test.dart
/// Optionally set BASE_URL at compile time to validate an authorized deployment.
void main() {
  const live = bool.fromEnvironment('SOURCE_SMOKE');

  test(
    'configured content source serves its public HTML homepage',
    () async {
      final source = Uri.parse(BaseService.baseUrl);
      expect(source.scheme, 'https', reason: 'Live source must use HTTPS');
      expect(source.host, isNotEmpty);
      expect(source.userInfo, isEmpty);

      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 8),
          followRedirects: true,
          maxRedirects: 5,
          responseType: ResponseType.plain,
          validateStatus: (status) => status != null,
          headers: const {'Accept': 'text/html,application/xhtml+xml'},
        ),
      );
      try {
        final response = await dio.get<String>(source.toString());
        expect(
          response.statusCode,
          inInclusiveRange(200, 299),
          reason: 'Configured source homepage should be available',
        );
        expect(
          (response.headers.value('content-type') ?? '').toLowerCase(),
          contains('text/html'),
          reason: 'Configured source should return an HTML document',
        );
        final document = html_parser.parse(response.data ?? '');
        expect(
          document.querySelector('title')?.text.trim(),
          isNotEmpty,
          reason: 'A live source response must be a rendered HTML page',
        );
        // Validate actual source-provided content links without baking in a
        // title, slug, or catalogue fixture that will go stale.
        final contentLinks = document
            .querySelectorAll('a[href]')
            .where((link) => link.text.trim().isNotEmpty)
            .toList();
        expect(
          contentLinks,
          isNotEmpty,
          reason: 'Homepage should contain real, labeled source links',
        );
      } finally {
        dio.close(force: true);
      }
    },
    skip: !live,
    timeout: const Timeout(Duration(seconds: 15)),
  );
}
