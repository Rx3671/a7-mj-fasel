// Live check of the retirement handling: a real host that answers 301 must be
// retired and its destination adopted. Skipped when there is no network.
import 'dart:convert';
import 'dart:io';

import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a retired host is followed to the host that serves now', () async {
    final service = MirrorStreamService();
    final qualities = await service.resolveQualities(
      title: 'The Last of Us',
      isSeries: true,
      seasonNumber: 2,
      episodeNumber: 3,
    );
    stdout.writeln(
      'base=${service.baseUrl} failure=${service.lastFailureReason} '
      'qualities=${qualities?.keys.toList()}',
    );
    if (qualities == null) {
      stdout.writeln('no network, not asserting');
      return;
    }
    expect(service.baseUrl, isNot(contains('web113018x')));
    expect(service.lastFailureReason, isEmpty);
    expect(qualities.values.first, endsWith('.m3u8'));
    stdout.writeln(jsonEncode(qualities.values.first));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
