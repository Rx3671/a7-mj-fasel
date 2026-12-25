/// Validates a mirror's embedded player page before loading it as a WebView
/// fallback. A 403 fallback must never turn an arbitrary stream URL into a
/// navigable page or leak a token to a different host.
String? trustedSourcePlayerPage(
  String? value, {
  required String mirrorBaseUrl,
}) {
  if (value == null || value.trim().isEmpty) return null;
  final uri = Uri.tryParse(value.trim());
  final base = Uri.tryParse(mirrorBaseUrl);
  if (uri == null || base == null) return null;
  if (uri.scheme != 'https' || uri.userInfo.isNotEmpty || uri.host.isEmpty) {
    return null;
  }
  if (uri.host.toLowerCase() != base.host.toLowerCase()) return null;
  if (uri.path != '/video_player') return null;
  if ((uri.queryParameters['player_token'] ?? '').isEmpty) return null;
  return uri.toString();
}

/// Returns the trusted fallback only after a native authorization refusal.
/// Direct provider links have their own server/quality recovery path.
String? sourcePlayerFallbackForFailure({
  required bool authorizationFailed,
  required bool isDirectStream,
  required String? playerPage,
  required String mirrorBaseUrl,
}) {
  if (!authorizationFailed || isDirectStream) return null;
  return trustedSourcePlayerPage(playerPage, mirrorBaseUrl: mirrorBaseUrl);
}
