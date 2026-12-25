import 'package:fasel_plus/features/player/source_player_fallback.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const base = 'https://mirror.example';

  test('accepts only the same-host HTTPS player page', () {
    const player =
        'https://mirror.example/video_player?player_token=public-test-token';
    expect(trustedSourcePlayerPage(player, mirrorBaseUrl: base), player);
  });

  test('uses source player only after native 403 on a mirror URL', () {
    const player =
        'https://mirror.example/video_player?player_token=public-test-token';
    expect(
      sourcePlayerFallbackForFailure(
        authorizationFailed: true,
        isDirectStream: false,
        playerPage: player,
        mirrorBaseUrl: base,
      ),
      player,
    );
    expect(
      sourcePlayerFallbackForFailure(
        authorizationFailed: false,
        isDirectStream: false,
        playerPage: player,
        mirrorBaseUrl: base,
      ),
      isNull,
    );
    expect(
      sourcePlayerFallbackForFailure(
        authorizationFailed: true,
        isDirectStream: true,
        playerPage: player,
        mirrorBaseUrl: base,
      ),
      isNull,
    );
  });

  test('rejects foreign hosts and unrelated paths', () {
    expect(
      trustedSourcePlayerPage(
        'https://evil.example/video_player?player_token=test',
        mirrorBaseUrl: base,
      ),
      isNull,
    );
    expect(
      trustedSourcePlayerPage(
        'https://mirror.example/episodes/x?player_token=test',
        mirrorBaseUrl: base,
      ),
      isNull,
    );
  });

  test('rejects insecure, credentialed, or tokenless URLs', () {
    for (final value in [
      'http://mirror.example/video_player?player_token=test',
      'https://user:pass@mirror.example/video_player?player_token=test',
      'https://mirror.example/video_player',
      '',
    ]) {
      expect(trustedSourcePlayerPage(value, mirrorBaseUrl: base), isNull);
    }
  });
}
