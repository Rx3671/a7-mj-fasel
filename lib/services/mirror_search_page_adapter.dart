import 'package:fasel_plus/services/hidden_webview/hidden_webview_bridge.dart';

import 'mirror_search_pipeline.dart';

/// Returns the effective catalogue origin after a successful WebView redirect.
/// Failed fetches and non-HTTP(S) landing URLs cannot change the origin.
Uri mirrorSearchBaseAfterWebView({
  required Uri currentBase,
  required HiddenWebViewDocumentResult result,
}) {
  if (!result.isSuccess) return currentBase;
  final landed = result.document!.url;
  if (landed.host.isEmpty ||
      !(landed.isScheme('http') || landed.isScheme('https'))) {
    return currentBase;
  }
  return landed.origin == currentBase.origin
      ? currentBase
      : Uri.parse(landed.origin);
}

/// Converts a typed hidden-WebView fetch into the page contract consumed by the
/// shared search-plan runner. The caller supplies the adopted catalogue base so
/// relative result links are resolved against the effective content origin.
MirrorSearchPage<T> mirrorSearchPageFromWebViewResult<T>({
  required HiddenWebViewDocumentResult result,
  required Uri base,
  required MirrorSearchPage<T> Function(String html, Uri base) parse,
}) {
  if (result.status == HiddenWebViewFetchStatus.challenge) {
    return const MirrorSearchPage(status: MirrorSearchPageStatus.challenge);
  }
  if (!result.isSuccess) {
    return const MirrorSearchPage(status: MirrorSearchPageStatus.unavailable);
  }
  return parse(result.document!.html, base);
}
