import 'package:html/parser.dart' as html_parser;

import 'fasel_http.dart' show isFaselGateway;

/// Native HTTP cannot truthfully synthesize navigator.userAgentData. Send the
/// effective User-Agent but do not invent Chrome/Brave or desktop client hints.
Map<String, String> mirrorDocumentHeaders({
  required String userAgent,
  required String accept,
  String? cookie,
}) => {
  'accept': accept,
  'accept-language': 'ar,en-US;q=0.9,en;q=0.8',
  'cache-control': 'no-cache',
  'pragma': 'no-cache',
  'upgrade-insecure-requests': '1',
  'User-Agent': userAgent,
  if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
};

final _waitTitle = RegExp(
  r'just a moment|attention required|checking your browser|verify you are human|'
  r'enable javascript and cookies|one more step|security verification|ddos protection|'
  r'لحظة|جاري التحقق|جارٍ التحقق|يتم التحقق|انتظر قليلا|انتظر قليلاً|تحقق من أنك',
  caseSensitive: false,
);

bool mirrorChallengePage(int status, String html) {
  if (status == 409 && html.trim().isEmpty) return true;
  final doc = html_parser.parse(html);
  if (_waitTitle.hasMatch(doc.querySelector('title')?.text ?? '')) return true;
  return doc.querySelector(
    '#challenge-form, #cf-challenge-running, #cf-please-wait, '
    '#cf-challenge-stage, iframe[src*="challenges.cloudflare.com"]',
  ) != null || html.contains('_cf_chl_opt');
}

/// A gateway's loaded document is not the content library, even after onLoad.
/// A generic error/ad document must not be accepted as successful recovery.
///
/// The final host serves a small landing page (menu links, canonical URL,
/// `og:site_name`) that carries none of the content selectors below, so that
/// document is accepted by its own navigation markup instead of a card.
bool mirrorContentDocumentReady(Uri? url, String html) {
  if (url == null ||
      url.scheme != 'https' ||
      url.host.isEmpty ||
      url.userInfo.isNotEmpty ||
      isFaselGateway(url.host) ||
      html.trim().isEmpty ||
      mirrorChallengePage(200, html)) {
    return false;
  }
  final doc = html_parser.parse(html);
  final hasContent = doc.querySelector(
    '#postList, .postDiv, #seasonList, .seasonDiv, #epAll, '
    '.streamBox, button.hd_btn, iframe[src*="video_player"]',
  ) != null;
  if (hasContent) return true;
  // Final-host landing/navigation document: site menu plus its own canonical.
  return doc.querySelector('link[rel="canonical"]') != null &&
      doc.querySelector('.subpage-link, #menu-primary, .navbar-nav') != null;
}
