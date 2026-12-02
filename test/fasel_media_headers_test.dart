import 'package:fasel_plus/services/fasel_http.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('media request matches browser source origin without player token', () {
    final headers = faselMediaHeaders(
      'test-agent',
      Uri.parse('https://mirror.example/video_player?player_token=fixture'),
      referer: 'https://mirror.example/video_player?player_token=fixture',
      cookie: 'content-session=fixture',
    );
    expect(headers['user-agent'], 'test-agent');
    expect(headers['origin'], 'https://mirror.example');
    expect(headers['referer'], 'https://mirror.example/');
    expect(headers.containsKey('cookie'), isFalse);
    expect(headers.values.any((value) => value.contains('fixture')), isFalse);
    // Captured browser segment request shape.
    expect(headers['sec-fetch-dest'], 'empty');
    expect(headers['sec-fetch-mode'], 'cors');
    expect(headers['sec-fetch-site'], 'cross-site');
  });

  test('download headers use minting origin rather than CDN origin', () {
    final headers = faselMediaHeaders(
      'test-agent',
      Uri.parse('https://cdn.example/master.m3u8'),
      referer: 'https://new-mirror.example/video_player?player_token=fixture',
    );
    expect(headers['origin'], 'https://new-mirror.example');
    expect(headers['referer'], 'https://new-mirror.example/');
  });

  test('relative watch referer is resolved before making native headers', () {
    final headers = faselMediaHeaders(
      'test-agent',
      Uri.parse('https://mirror.example/watch/123'),
      referer: '/watch/123',
    );
    expect(headers['origin'], 'https://mirror.example');
    expect(headers['referer'], 'https://mirror.example/');
  });

  test('invalid or local source does not emit native origin or referer', () {
    for (final source in [
      'file:///video.mp4',
      '/watch/123',
      'https://user:password@mirror.example/watch',
    ]) {
      final headers = faselMediaHeaders('test-agent', Uri.parse(source));
      expect(headers.containsKey('origin'), isFalse);
      expect(headers.containsKey('referer'), isFalse);
    }
  });
}
