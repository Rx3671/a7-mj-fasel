// Live check of the re-mint path: a refused link must be replaced by a new
// signature for the same item, from the page it was minted on.
import 'dart:io';

import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:flutter_test/flutter_test.dart';

String stamp(String url) => RegExp(r'/(\d{10})/').firstMatch(url)?.group(1) ?? '?';

void main() {
  test('a new signature is minted instead of replaying the old link', () async {
    final service = MirrorStreamService();
    final first = await service.resolveQualities(
      title: 'The Last of Us',
      isSeries: true,
      seasonNumber: 2,
      episodeNumber: 3,
    );
    if (first == null) {
      stdout.writeln('no network, not asserting');
      return;
    }
    final mint = service.lastMintPage;
    stdout.writeln('first: ${first.keys.toList()} page=${Uri.parse(mint!).path}');

    final renewed = await service.renewQualities(
      title: 'The Last of Us',
      isSeries: true,
      seasonHint: 2,
      episodeHint: 3,
    );
    stdout.writeln('renewed: ${renewed?.keys.toList()} failure=${service.lastFailureReason}');

    expect(renewed, isNotNull);
    expect(renewed!.keys.toSet(), first.keys.toSet());
    for (final key in renewed.keys) {
      expect(renewed[key], isNot(first[key]), reason: 'quality $key kept the old link');
      expect(stamp(renewed[key]!), isNot(stamp(first[key]!)));
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
