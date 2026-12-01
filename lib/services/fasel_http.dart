typedef FaselLanding = ({int status, Uri? uri});

bool isFaselGateway(String host) => const {
  'faselhd.cc', 'www.faselhd.cc', 'fasel-hd.co', 'www.fasel-hd.co',
}.contains(host.toLowerCase());

/// [follow] returns the response after the HTTP client's redirect chain ends.
Future<String?> resolveFaselDestination(
  Iterable<String> seeds,
  Future<FaselLanding> Function(String seed) follow,
) async {
  for (final seed in seeds.toSet()) {
    final result = await follow(seed);
    final uri = result.uri;
    if (result.status < 200 || result.status >= 300 || uri == null ||
        uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty ||
        isFaselGateway(uri.host)) {
      continue;
    }
    return uri.origin + uri.path.replaceFirst(RegExp(r'/+$'), '');
  }
  return null;
}

/// Headers for a **media** request (playlist, variant, segment).
///
/// The signature in a stream URL carries the client IP and dies six hours after
/// minting, so the CDN only answers the client it was minted for: correct IP
/// `200`, one altered octet `403` (measured). Two headers decide that identity —
/// the playback User-Agent and the `cf_clearance` session.
///
/// [referer] must be the page that minted the link, not its origin: the CDN
/// refuses a link whose Referer is only the host root (measured `403`), and
/// accepts the minting page. It also satisfies a CDN that only checks the
/// Referer domain.
Map<String, String> faselMediaHeaders(
  String userAgent,
  Uri page, {
  String? referer,
  String? cookie,
}) => {
  'user-agent': userAgent,
  'accept': '*/*',
  'accept-language': 'ar;q=0.8',
  'cache-control': 'no-cache',
  'pragma': 'no-cache',
  if (cookie != null && cookie.isNotEmpty) 'cookie': cookie,
  if (referer != null && referer.isNotEmpty) 'referer': referer,
  if (page.scheme == 'https' && page.host.isNotEmpty) 'origin': page.origin,
};
