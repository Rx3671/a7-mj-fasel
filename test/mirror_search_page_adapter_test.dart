import 'dart:io';

import 'package:fasel_plus/services/hidden_webview/hidden_webview_bridge.dart';
import 'package:fasel_plus/services/mirror_search_page_adapter.dart';
import 'package:fasel_plus/services/mirror_search_pipeline.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const origin = 'https://content.example/';
  late String fixture;
  late Uri base;

  setUpAll(() {
    fixture = File(
      'test/fixtures/mirror_search_melania.html',
    ).readAsStringSync();
    base = Uri.parse(origin);
  });

  test(
    'HTTP HTML and successful WebView capture yield the same search page',
    () {
      final httpPage = MirrorStreamService.parseSearchPage(fixture, base);
      final webViewPage = mirrorSearchPageFromWebViewResult(
        result: HiddenWebViewDocumentResult(
          status: HiddenWebViewFetchStatus.success,
          document: HiddenWebViewDocument(
            html: fixture,
            url: Uri.parse('https://content.example/?s=Melania'),
            userAgent: 'fixture-agent',
            cookie: '',
          ),
        ),
        base: base,
        parse: MirrorStreamService.parseSearchPage,
      );

      expect(webViewPage.status, httpPage.status);
      expect(webViewPage.items.map(_identity), httpPage.items.map(_identity));
      expect(webViewPage.items, hasLength(2));
      expect(webViewPage.items.first.url, httpPage.items.first.url);
    },
  );

  test(
    'both page sources select the same exact result through the plan',
    () async {
      final httpPage = MirrorStreamService.parseSearchPage(fixture, base);
      final webViewPage = mirrorSearchPageFromWebViewResult(
        result: HiddenWebViewDocumentResult(
          status: HiddenWebViewFetchStatus.success,
          document: HiddenWebViewDocument(
            html: fixture,
            url: Uri.parse('https://content.example/?s=Melania'),
            userAgent: 'fixture-agent',
            cookie: '',
          ),
        ),
        base: base,
        parse: MirrorStreamService.parseSearchPage,
      );

      Future<MirrorSearchPlanResult<MirrorResult>> run(
        MirrorSearchPage<MirrorResult> page,
      ) => runMirrorSearchPlan<MirrorResult>(
        attempts: [const (term: 'Melania', target: 'Melania: The Series')],
        fetchPage: (_, _) async => page,
        selectMatch: (items, target) =>
            MirrorStreamService.bestSearchMatch(items, target, isSeries: true),
      );

      final httpResult = await run(httpPage);
      final webViewResult = await run(webViewPage);

      expect(httpResult.status, MirrorSearchStatus.matched);
      expect(webViewResult.status, httpResult.status);
      expect(webViewResult.match?.url, httpResult.match?.url);
    },
  );

  test('relative card links use the adopted WebView origin', () {
    const relativeHtml =
        '<div class="postDiv"><a href="/series/example">'
        '<span class="h1">Example Series</span></a></div>';
    final currentBase = Uri.parse('http://adopted.example/');
    final webViewResult = HiddenWebViewDocumentResult(
      status: HiddenWebViewFetchStatus.success,
      document: HiddenWebViewDocument(
        html: relativeHtml,
        url: Uri.parse('https://adopted.example:8443/?s=Example'),
        userAgent: 'fixture-agent',
        cookie: '',
      ),
    );
    final adoptedBase = mirrorSearchBaseAfterWebView(
      currentBase: currentBase,
      result: webViewResult,
    );
    final page = mirrorSearchPageFromWebViewResult(
      result: webViewResult,
      base: adoptedBase,
      parse: MirrorStreamService.parseSearchPage,
    );

    expect(adoptedBase.origin, 'https://adopted.example:8443');
    expect(
      page.items.single.url,
      'https://adopted.example:8443/series/example',
    );
  });

  test('WebView challenge and timeout cannot masquerade as empty results', () {
    final challenge = mirrorSearchPageFromWebViewResult<MirrorResult>(
      result: const HiddenWebViewDocumentResult(
        status: HiddenWebViewFetchStatus.challenge,
      ),
      base: base,
      parse: MirrorStreamService.parseSearchPage,
    );
    final timeout = mirrorSearchPageFromWebViewResult<MirrorResult>(
      result: const HiddenWebViewDocumentResult(
        status: HiddenWebViewFetchStatus.timeout,
      ),
      base: base,
      parse: MirrorStreamService.parseSearchPage,
    );

    expect(challenge.status, MirrorSearchPageStatus.challenge);
    expect(timeout.status, MirrorSearchPageStatus.unavailable);
    expect(timeout.items, isEmpty);
  });
}

String _identity(MirrorResult result) =>
    '${result.title}|${result.url}|${result.isSeries}';
