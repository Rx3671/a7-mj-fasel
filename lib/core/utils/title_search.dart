/// Produces a second search term for catalogues that omit title punctuation.
String titleSearchFallback(String title) => title
    .replaceAll(RegExp(r'[-‐‑‒–—−_?!؟！？:：.．]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
