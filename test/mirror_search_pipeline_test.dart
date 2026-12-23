import 'package:fasel_plus/services/mirror_search_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const attempts = [
    (term: 'primary', target: 'primary'),
    (term: 'fallback', target: 'fallback'),
  ];

  test('returns a page-one match without fetching page two', () async {
    final calls = <String>[];
    final result = await runMirrorSearchPlan<String>(
      attempts: attempts,
      fetchPage: (term, page) async {
        calls.add('$term:$page');
        return const MirrorSearchPage(
          status: MirrorSearchPageStatus.results,
          items: ['primary'],
          hasMorePages: true,
        );
      },
      selectMatch: (items, target) => items.contains(target) ? target : null,
    );

    expect(result.status, MirrorSearchStatus.matched);
    expect(result.match, 'primary');
    expect(calls, ['primary:1']);
  });

  test('uses page-two evidence and then proceeds to the next query', () async {
    final calls = <String>[];
    final result = await runMirrorSearchPlan<String>(
      attempts: attempts,
      fetchPage: (term, page) async {
        calls.add('$term:$page');
        if (term == 'primary' && page == 1) {
          return const MirrorSearchPage(
            status: MirrorSearchPageStatus.results,
            items: ['other'],
            hasMorePages: true,
          );
        }
        if (term == 'primary') {
          return const MirrorSearchPage(status: MirrorSearchPageStatus.empty);
        }
        return const MirrorSearchPage(
          status: MirrorSearchPageStatus.results,
          items: ['fallback'],
        );
      },
      selectMatch: (items, target) => items.contains(target) ? target : null,
    );

    expect(result.status, MirrorSearchStatus.matched);
    expect(result.match, 'fallback');
    expect(calls, ['primary:1', 'primary:2', 'fallback:1']);
  });

  test('keeps the page budget bounded even when every page is full', () async {
    final calls = <int>[];
    final result = await runMirrorSearchPlan<String>(
      attempts: [const (term: 'query', target: 'missing')],
      fetchPage: (_, page) async {
        calls.add(page);
        return const MirrorSearchPage(
          status: MirrorSearchPageStatus.results,
          items: ['other'],
          hasMorePages: true,
        );
      },
      selectMatch: (_, _) => null,
      pageSize: 1,
      maxPages: 2,
    );

    expect(result.status, MirrorSearchStatus.noMatch);
    expect(calls, [1, 2]);
  });

  test('stops page traversal on a short page', () async {
    final calls = <int>[];
    final result = await runMirrorSearchPlan<String>(
      attempts: [const (term: 'query', target: 'missing')],
      fetchPage: (_, page) async {
        calls.add(page);
        return const MirrorSearchPage(
          status: MirrorSearchPageStatus.results,
          items: ['other'],
          hasMorePages: false,
        );
      },
      selectMatch: (_, _) => null,
    );

    expect(result.status, MirrorSearchStatus.noMatch);
    expect(calls, [1]);
  });

  test(
    'does not retry query terms after challenge or transport failure',
    () async {
      for (final pageStatus in [
        MirrorSearchPageStatus.challenge,
        MirrorSearchPageStatus.unavailable,
      ]) {
        final calls = <String>[];
        final result = await runMirrorSearchPlan<String>(
          attempts: attempts,
          fetchPage: (term, page) async {
            calls.add('$term:$page');
            return MirrorSearchPage(status: pageStatus);
          },
          selectMatch: (_, _) => null,
        );

        expect(calls, ['primary:1']);
        expect(
          result.status,
          pageStatus == MirrorSearchPageStatus.challenge
              ? MirrorSearchStatus.challenge
              : MirrorSearchStatus.unavailable,
        );
      }
    },
  );

  test('uses page two after a full but unparseable page one', () async {
    final calls = <int>[];
    final result = await runMirrorSearchPlan<String>(
      attempts: [const (term: 'query', target: 'wanted')],
      fetchPage: (_, page) async {
        calls.add(page);
        return page == 1
            ? const MirrorSearchPage(
                status: MirrorSearchPageStatus.invalidDom,
                hasMorePages: true,
              )
            : const MirrorSearchPage(
                status: MirrorSearchPageStatus.results,
                items: ['wanted'],
              );
      },
      selectMatch: (items, target) => items.contains(target) ? target : null,
    );

    expect(result.status, MirrorSearchStatus.matched);
    expect(result.match, 'wanted');
    expect(calls, [1, 2]);
  });

  test('reports invalid DOM only when no later attempt matches', () async {
    final result = await runMirrorSearchPlan<String>(
      attempts: attempts,
      fetchPage: (term, _) async => term == 'primary'
          ? const MirrorSearchPage(status: MirrorSearchPageStatus.invalidDom)
          : const MirrorSearchPage(
              status: MirrorSearchPageStatus.results,
              items: ['fallback'],
            ),
      selectMatch: (items, target) => items.contains(target) ? target : null,
    );

    expect(result.status, MirrorSearchStatus.matched);
    expect(result.match, 'fallback');
  });
}
