import 'package:fasel_plus/services/mirror_search_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('total page budget includes pagination and fallback terms', () async {
    final calls = <String>[];
    final result = await runMirrorSearchPlan<String>(
      attempts: [
        for (var index = 0; index < 9; index++)
          (term: 'variant$index', target: 'wanted'),
      ],
      fetchPage: (term, page) async {
        calls.add('$term:$page');
        return const MirrorSearchPage(
          status: MirrorSearchPageStatus.results,
          items: ['other'],
          hasMorePages: true,
        );
      },
      selectMatch: (items, target) => items.contains(target) ? target : null,
      maxPages: 2,
      maxPagesFetched: 5,
    );
    expect(calls, [
      'variant0:1',
      'variant0:2',
      'variant1:1',
      'variant1:2',
      'variant2:1',
    ]);
    expect(result.pagesFetched, 5);
    expect(result.attemptsTried, 3);
    expect(result.status, MirrorSearchStatus.noMatch);
  });

  test('budget still returns a match on its final permitted page', () async {
    final result = await runMirrorSearchPlan<String>(
      attempts: const [
        (term: 'first', target: 'wanted'),
        (term: 'second', target: 'wanted'),
      ],
      fetchPage: (term, _) async => MirrorSearchPage(
        status: MirrorSearchPageStatus.results,
        items: [term == 'second' ? 'wanted' : 'other'],
      ),
      selectMatch: (items, target) => items.contains(target) ? target : null,
      maxPagesFetched: 2,
    );
    expect(result.status, MirrorSearchStatus.matched);
    expect(result.match, 'wanted');
    expect(result.pagesFetched, 2);
  });
}
