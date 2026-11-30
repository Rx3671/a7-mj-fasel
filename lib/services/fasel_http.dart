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

Map<String, String> faselMediaHeaders(String userAgent, Uri page) => {
  'user-agent': userAgent,
  'accept': '*/*',
  'accept-language': 'ar;q=0.8',
  'cache-control': 'no-cache',
  'pragma': 'no-cache',
  if (page.scheme == 'https' && page.host.isNotEmpty) ...{
    'referer': '${page.origin}/',
    'origin': page.origin,
  },
};
