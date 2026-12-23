import 'package:fasel_plus/services/mirror_search_pipeline.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const base = 'https://mirror.test/';

  test('classifies parsed cards and exposes page-size pagination evidence', () {
    final html = StringBuffer('<html><body>');
    for (var index = 0; index < 23; index++) {
      html.write(
        '<div class="postDiv"><a href="/movie-$index">'
        '<div class="h1">Movie $index</div></a></div>',
      );
    }
    // The 24th raw card is malformed. Pagination must use raw card count, not
    // only successfully parsed cards, or the actual page 2 would be skipped.
    html.write('<div class="postDiv">broken card</div></body></html>');

    final page = MirrorStreamService.parseSearchPage(
      html.toString(),
      Uri.parse(base),
    );

    expect(page.status, MirrorSearchPageStatus.results);
    expect(page.items, hasLength(23));
    expect(page.hasMorePages, isTrue);
  });

  test('follows an explicit next-page link even on a short page', () {
    const html =
        '<div class="postDiv"><a href="/one">'
        '<span class="h1">One</span></a></div>'
        '<a rel="next" href="/?s=One&paged=2">Next</a>';
    final page = MirrorStreamService.parseSearchPage(html, Uri.parse(base));

    expect(page.items, hasLength(1));
    expect(page.hasMorePages, isTrue);
  });

  test('separates no-card page from unparseable card markup', () {
    final empty = MirrorStreamService.parseSearchPage(
      '<html><body><p>No results</p></body></html>',
      Uri.parse(base),
    );
    final invalid = MirrorStreamService.parseSearchPage(
      '<html><body><div class="postDiv"><a href="/broken">No heading</a>'
      '</div></body></html>',
      Uri.parse(base),
    );
    final invalidFullPage = MirrorStreamService.parseSearchPage(
      List.filled(24, '<div class="postDiv">broken</div>').join(),
      Uri.parse(base),
    );

    expect(empty.status, MirrorSearchPageStatus.empty);
    expect(invalid.status, MirrorSearchPageStatus.invalidDom);
    expect(invalidFullPage.status, MirrorSearchPageStatus.invalidDom);
    expect(invalidFullPage.hasMorePages, isTrue);
  });

  test('empty response body remains distinct from transport unavailable', () {
    final page = MirrorStreamService.parseSearchPage('', Uri.parse(base));

    expect(page.status, MirrorSearchPageStatus.empty);
    expect(
      const MirrorSearchPage<String>(
        status: MirrorSearchPageStatus.unavailable,
      ).status,
      MirrorSearchPageStatus.unavailable,
    );
  });
}
