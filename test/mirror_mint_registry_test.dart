import 'package:fasel_plus/services/mirror_mint_registry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MirrorMintRegistry', () {
    test(
      'renewal reads fresh player tokens from this context content page',
      () async {
        const contextA = 'm|film-a|0|0';
        const contentA = 'https://mirror.example/movies/film-a';
        const oldPlayerA =
            'https://mirror.example/video_player?player_token=old-a';
        const oldStreamA =
            'https://master.c.scdns.io/stream/v2/film-a/master.m3u8';
        const contentB = 'https://mirror.example/episodes/show-b-s1e2';
        const playerB = 'https://mirror.example/video_player?player_token=b';
        const freshPlayerA =
            'https://mirror.example/video_player?player_token=fresh-a';
        const freshMaster = 'https://cdn.example/fresh-a/master.m3u8';
        final registry = MirrorMintRegistry();

        registry.remember(
          contextKey: contextA,
          contentPage: contentA,
          playerPage: oldPlayerA,
          streamUrls: const [oldStreamA],
        );
        registry.remember(
          contextKey: 's|show-b|1|2',
          contentPage: contentB,
          playerPage: playerB,
          streamUrls: const ['https://cdn.example/b/master.m3u8'],
        );

        String? tokenSource;
        String? playerReferer;
        final renewed = await registry.renew(
          contextKey: contextA,
          loadPlayerTokens: (page) async {
            tokenSource = page;
            return const [freshPlayerA];
          },
          loadHttpQualities: (player, referer) async {
            expect(player, freshPlayerA);
            playerReferer = referer;
            return const {'auto': freshMaster};
          },
          loadWebViewQualities: (_) async => null,
        );

        expect(tokenSource, contentA);
        expect(tokenSource, isNot(oldPlayerA));
        expect(playerReferer, contentA);
        expect(renewed, isNotNull);
        expect(renewed!.contentPage, contentA);
        expect(renewed.playerPage, freshPlayerA);
        expect(renewed.qualities['auto'], freshMaster);
        expect(registry.playerPageFor(freshMaster), freshPlayerA);
        expect(registry.referenceFor(contextA)?.contentPage, contentA);
        expect(registry.referenceFor(contextA)?.playerPage, freshPlayerA);
        // Looking up a previous URL is independent of whichever context was
        // remembered most recently.
        expect(registry.playerPageFor(oldStreamA), oldPlayerA);
        expect(
          registry.playerPageFor(
            oldStreamA.replaceFirst(
              'master.c.scdns.io',
              'master-premium.c.scdns.io',
            ),
          ),
          isNull,
        );
        expect(
          registry.playerPageFor('https://cdn.example/b/master.m3u8'),
          playerB,
        );
      },
    );

    test(
      'uses the selected alternate token when HTTP falls back to WebView',
      () async {
        const content = 'https://mirror.example/movies/item';
        const first = 'https://mirror.example/video_player?player_token=first';
        const second =
            'https://mirror.example/video_player?player_token=second';
        const webMaster = 'https://cdn.example/webview/master.m3u8';
        final registry = MirrorMintRegistry();
        registry.remember(
          contextKey: 'm|item|0|0',
          contentPage: content,
          playerPage: first,
          streamUrls: const ['https://cdn.example/old/master.m3u8'],
        );
        final calls = <String>[];

        final renewed = await registry.renew(
          contextKey: 'm|item|0|0',
          loadPlayerTokens: (page) async {
            calls.add('tokens:$page');
            return const [first, second];
          },
          loadHttpQualities: (player, referer) async {
            calls.add('http:$player:$referer');
            return const {};
          },
          loadWebViewQualities: (player) async {
            calls.add('webview:$player');
            return player == second ? const {'auto': webMaster} : null;
          },
        );

        expect(renewed, isNotNull);
        expect(renewed!.contentPage, content);
        expect(renewed.playerPage, second);
        expect(renewed.qualities['auto'], webMaster);
        expect(registry.playerPageFor(webMaster), second);
        expect(registry.referenceFor('m|item|0|0')?.playerPage, second);
        expect(calls, [
          'tokens:$content',
          'http:$first:$content',
          'webview:$first',
          'http:$second:$content',
          'webview:$second',
        ]);
      },
    );

    test(
      'fallback mints a new player page from the exact content-page referer',
      () async {
        const context = 's|series|1|2';
        const content = 'https://mirror.example/episodes/series-s1-e2';
        const consumed =
            'https://mirror.example/video_player?player_token=consumed';
        const fresh = 'https://mirror.example/video_player?player_token=fresh';
        final registry = MirrorMintRegistry();
        registry.remember(
          contextKey: context,
          contentPage: content,
          playerPage: consumed,
          streamUrls: const ['https://cdn.example/old/master.m3u8'],
        );

        String? requestedFrom;
        final fallback = await registry.freshPlayerPageForFallback(
          contextKey: context,
          previouslyUsedPlayerPage: consumed,
          loadPlayerTokens: (page) async {
            requestedFrom = page;
            return const [consumed, fresh];
          },
        );

        expect(requestedFrom, content);
        expect(fallback?.contentPage, content);
        expect(fallback?.playerPage, fresh);
        expect(fallback?.playerPage, isNot(consumed));
      },
    );

    test(
      'missing or failed fresh association never returns cached qualities',
      () async {
        final registry = MirrorMintRegistry();
        var fetchCalls = 0;
        Future<List<String>> loadTokens(String page) async {
          fetchCalls++;
          return const <String>[];
        }

        Future<Map<String, String>> loadHttp(
          String player,
          String content,
        ) async => const <String, String>{};

        Future<Map<String, String>?> loadWebView(String player) async => null;

        expect(
          await registry.renew(
            contextKey: 'm|unknown|0|0',
            loadPlayerTokens: loadTokens,
            loadHttpQualities: loadHttp,
            loadWebViewQualities: loadWebView,
          ),
          isNull,
        );
        expect(fetchCalls, 0);

        registry.remember(
          contextKey: 'm|known|0|0',
          contentPage: 'https://mirror.example/movies/known',
          playerPage: 'https://mirror.example/video_player?player_token=old',
          streamUrls: const ['https://cdn.example/stale/master.m3u8'],
        );
        expect(
          await registry.renew(
            contextKey: 'm|known|0|0',
            loadPlayerTokens: loadTokens,
            loadHttpQualities: loadHttp,
            loadWebViewQualities: loadWebView,
          ),
          isNull,
        );
        expect(fetchCalls, 1);
        expect(
          registry.playerPageFor('https://cdn.example/stale/master.m3u8'),
          'https://mirror.example/video_player?player_token=old',
        );
      },
    );
  });
}
