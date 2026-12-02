typedef FaselLanding = ({int status, Uri? uri});

bool isFaselGateway(String host) => const {
  'faselhd.cc',
  'www.faselhd.cc',
  'fasel-hd.co',
  'www.fasel-hd.co',
}.contains(host.toLowerCase());

/// [follow] returns the response after the HTTP client's redirect chain ends.
Future<String?> resolveFaselDestination(
  Iterable<String> seeds,
  Future<FaselLanding> Function(String seed) follow,
) async {
  for (final seed in seeds.toSet()) {
    final result = await follow(seed);
    final uri = result.uri;
    if (result.status < 200 ||
        result.status >= 300 ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        isFaselGateway(uri.host)) {
      continue;
    }
    return uri.origin + uri.path.replaceFirst(RegExp(r'/+$'), '');
  }
  return null;
}

/// Headers for a **media** request (playlist, variant, segment).
///
/// Live browser HLS requests send the source origin and its root as Referer,
/// not the token-bearing player URL. Content-site cookies are not CDN cookies
/// and must not be copied to every playlist/segment host. [cookie] is retained
/// for source compatibility only; cookie ownership belongs to the HTTP jar.
Map<String, String> faselMediaHeaders(
  String userAgent,
  Uri page, {
  String? referer,
  String? cookie,
}) {
  final source = referer == null || referer.isEmpty
      ? page
      : page.resolve(referer);
  final hasSource =
      source.scheme == 'https' &&
      source.host.isNotEmpty &&
      source.userInfo.isEmpty;
  return {
    'user-agent': userAgent,
    'accept': '*/*',
    'accept-language': 'ar;q=0.8',
    'cache-control': 'no-cache',
    'pragma': 'no-cache',
    // The browser requests each playlist/segment as a CORS subresource; a
    // fetch-metadata-shaped request is what the edge sees on the site itself.
    'sec-fetch-dest': 'empty',
    'sec-fetch-mode': 'cors',
    'sec-fetch-site': 'cross-site',
    if (hasSource) 'referer': '${source.origin}/',
    if (hasSource) 'origin': source.origin,
  };
}
