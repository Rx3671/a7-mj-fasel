/// Typed outcome of fetching and parsing one mirror search page.
enum MirrorSearchPageStatus {
  results,
  empty,
  unavailable,
  challenge,
  invalidDom,
}

/// Parsed page plus pagination evidence from the fetched document.
class MirrorSearchPage<T> {
  const MirrorSearchPage({
    required this.status,
    this.items = const [],
    this.hasMorePages = false,
  });

  final MirrorSearchPageStatus status;
  final List<T> items;
  final bool hasMorePages;
}

enum MirrorSearchStatus { matched, noMatch, unavailable, challenge, invalidDom }

/// Result of a bounded, ordered query/page search plan.
class MirrorSearchPlanResult<T> {
  const MirrorSearchPlanResult({
    required this.status,
    this.match,
    required this.pagesFetched,
    required this.attemptsTried,
  });

  final MirrorSearchStatus status;
  final T? match;
  final int pagesFetched;
  final int attemptsTried;
}

/// Runs the same ordered query and pagination policy for HTTP and WebView.
///
/// A transport failure or challenge stops immediately; an empty page ends only
/// that term. Invalid markup is remembered while later query variants are tried.
/// [hasMorePages] is supplied by the fetcher so malformed cards do not hide a
/// real page 2 merely because fewer than [pageSize] cards parsed successfully.
/// [maxPagesFetched] optionally caps the total requests across all query variants.
Future<MirrorSearchPlanResult<T>> runMirrorSearchPlan<T>({
  required Iterable<({String term, String target})> attempts,
  required Future<MirrorSearchPage<T>> Function(String term, int page)
  fetchPage,
  required T? Function(List<T> items, String target) selectMatch,
  int pageSize = 24,
  int maxPages = 2,
  int? maxPagesFetched,
}) async {
  var pagesFetched = 0;
  var attemptsTried = 0;
  var sawInvalidDom = false;

  for (final attempt in attempts) {
    if (maxPagesFetched != null && pagesFetched >= maxPagesFetched) break;
    attemptsTried++;
    for (var page = 1; page <= maxPages; page++) {
      if (maxPagesFetched != null && pagesFetched >= maxPagesFetched) break;
      final fetched = await fetchPage(attempt.term, page);
      pagesFetched++;
      switch (fetched.status) {
        case MirrorSearchPageStatus.challenge:
          return MirrorSearchPlanResult(
            status: MirrorSearchStatus.challenge,
            pagesFetched: pagesFetched,
            attemptsTried: attemptsTried,
          );
        case MirrorSearchPageStatus.unavailable:
          return MirrorSearchPlanResult(
            status: MirrorSearchStatus.unavailable,
            pagesFetched: pagesFetched,
            attemptsTried: attemptsTried,
          );
        case MirrorSearchPageStatus.invalidDom:
          sawInvalidDom = true;
          if (fetched.hasMorePages) continue;
          break;
        case MirrorSearchPageStatus.empty:
          break;
        case MirrorSearchPageStatus.results:
          final match = selectMatch(fetched.items, attempt.target);
          if (match != null) {
            return MirrorSearchPlanResult(
              status: MirrorSearchStatus.matched,
              match: match,
              pagesFetched: pagesFetched,
              attemptsTried: attemptsTried,
            );
          }
          if (fetched.hasMorePages || fetched.items.length >= pageSize) {
            continue;
          }
          break;
      }
      break;
    }
  }

  return MirrorSearchPlanResult(
    status: sawInvalidDom
        ? MirrorSearchStatus.invalidDom
        : MirrorSearchStatus.noMatch,
    pagesFetched: pagesFetched,
    attemptsTried: attemptsTried,
  );
}
