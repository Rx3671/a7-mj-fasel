import 'package:fasel_plus/core/utils/bounded_cache.dart';

/// The mirror document and player document associated with one resolved item.
///
/// Renewal starts at [contentPage] to mint a fresh player token. [playerPage]
/// is the player document that minted the current stream URL and is retained as
/// its playback Referer.
class MirrorMintReference {
  final String contentPage;
  final String playerPage;

  const MirrorMintReference({
    required this.contentPage,
    required this.playerPage,
  });
}

typedef MirrorRenewedPlayback = ({
  Map<String, String> qualities,
  String contentPage,
  String playerPage,
});

/// Bounded, per-item provenance for mirror HLS links.
///
/// The cache key supplied by the caller identifies title/type/season/episode;
/// it is deliberately separate from the process-wide "last player" value.
class MirrorMintRegistry {
  MirrorMintRegistry({int maxContexts = 120, int maxStreamUrls = 240})
    : _contexts = BoundedCache(maxSize: maxContexts),
      _streamPlayers = BoundedCache(maxSize: maxStreamUrls);

  final BoundedCache<String, MirrorMintReference> _contexts;
  final BoundedCache<String, String> _streamPlayers;

  void remember({
    required String contextKey,
    required String contentPage,
    required String playerPage,
    required Iterable<String> streamUrls,
  }) {
    if (contextKey.isEmpty || contentPage.isEmpty || playerPage.isEmpty) return;
    _contexts.put(
      contextKey,
      MirrorMintReference(contentPage: contentPage, playerPage: playerPage),
    );
    for (final streamUrl in streamUrls) {
      if (streamUrl.isNotEmpty) _streamPlayers.put(streamUrl, playerPage);
    }
  }

  MirrorMintReference? referenceFor(String contextKey) =>
      _contexts.get(contextKey);

  /// Returns the player document that minted this exact URL, never the most
  /// recently resolved item's player document.
  String? playerPageFor(String streamUrl) {
    if (streamUrl.isEmpty) return null;
    return _streamPlayers.get(streamUrl);
  }

  /// Gets an unused source-player page from a freshly rendered content page.
  ///
  /// The existing [MirrorMintReference.playerPage] was already opened to
  /// extract qualities. Tokens are single-use, so the fallback must mint again
  /// from [MirrorMintReference.contentPage] and must not return that old token.
  Future<MirrorMintReference?> freshPlayerPageForFallback({
    required String contextKey,
    required String? previouslyUsedPlayerPage,
    required Future<List<String>> Function(String contentPage) loadPlayerTokens,
    int maxPlayerServers = 3,
  }) async {
    final existing = referenceFor(contextKey);
    if (existing == null) return null;

    final tokens = await loadPlayerTokens(existing.contentPage);
    final previous = previouslyUsedPlayerPage?.trim();
    for (final rawToken in tokens.take(maxPlayerServers)) {
      final token = rawToken.trim();
      if (token.isEmpty || token == previous) continue;
      return MirrorMintReference(
        contentPage: existing.contentPage,
        playerPage: token,
      );
    }
    return null;
  }

  /// Re-mints from the item's content document, not from its old player page.
  ///
  /// Returns `null` when no association exists or no fresh player succeeds.
  /// It intentionally has no cached-quality fallback: returning the previous
  /// signed URL after a failed renewal would recreate the same authorization
  /// failure.
  Future<MirrorRenewedPlayback?> renew({
    required String contextKey,
    required Future<List<String>> Function(String contentPage) loadPlayerTokens,
    required Future<Map<String, String>> Function(
      String playerPage,
      String contentPage,
    )
    loadHttpQualities,
    required Future<Map<String, String>?> Function(String playerPage)
    loadWebViewQualities,
    int maxPlayerServers = 3,
  }) async {
    final reference = _contexts.get(contextKey);
    if (reference == null) return null;

    final tokens = await loadPlayerTokens(reference.contentPage);
    for (final playerPage in tokens.take(maxPlayerServers)) {
      final httpQualities = await loadHttpQualities(
        playerPage,
        reference.contentPage,
      );
      if (httpQualities.isNotEmpty) {
        return _recordRenewal(contextKey, reference, playerPage, httpQualities);
      }

      final renderedQualities = await loadWebViewQualities(playerPage);
      if (renderedQualities != null && renderedQualities.isNotEmpty) {
        return _recordRenewal(
          contextKey,
          reference,
          playerPage,
          renderedQualities,
        );
      }
    }
    return null;
  }

  MirrorRenewedPlayback _recordRenewal(
    String contextKey,
    MirrorMintReference reference,
    String playerPage,
    Map<String, String> qualities,
  ) {
    remember(
      contextKey: contextKey,
      contentPage: reference.contentPage,
      playerPage: playerPage,
      streamUrls: qualities.values,
    );
    return (
      qualities: qualities,
      contentPage: reference.contentPage,
      playerPage: playerPage,
    );
  }
}
