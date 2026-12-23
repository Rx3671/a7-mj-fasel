import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MirrorStreamService - parsing', () {
    test('season six is selected by its label on a reversed list', () {
      expect(MirrorStreamService.seasonNumberForLabel('الموسم السادس', 0), 6);
      expect(MirrorStreamService.seasonNumberForLabel('موسم ٦', 0), 6);
      expect(MirrorStreamService.parseEpisodeMarkers('الحلقة ٣').episode, 3);
    });

    test('extracts season/episode markers from Arabic titles', () {
      final a = MirrorStreamService.parseEpisodeMarkers(
        'مسلسل Melania: The Series الموسم الاول – الحلقة 3',
      );
      expect(a.season, 1);
      expect(a.episode, 3);

      final b = MirrorStreamService.parseEpisodeMarkers(
        'مسلسل X الموسم 2 - الحلقة 12',
      );
      expect(b.season, 2);
      expect(b.episode, 12);

      final c = MirrorStreamService.parseEpisodeMarkers('الحلقة ٤');
      expect(c.episode, 4);
    });

    test('accepts slug separators around the episode marker', () {
      // Watch URLs carry the markers with dashes, not spaces.
      final a = MirrorStreamService.parseEpisodeMarkers(
        'مسلسل The Mentalist الموسم الاول الحلقة 3',
      );
      expect(a.season, 1);
      expect(a.episode, 3);

      final b = MirrorStreamService.parseEpisodeMarkers(
        'مسلسل-mentalist-الموسم-الاول-الحلقة-12',
      );
      expect(b.season, 1);
      expect(b.episode, 12);
    });

    test('different episodes of the same show give different markers', () {
      // The bug this covers: every episode resolved to episode 1, so the mirror
      // cache served the first episode for whichever one was opened.
      final e1 = MirrorStreamService.parseEpisodeMarkers('الحلقة 1');
      final e3 = MirrorStreamService.parseEpisodeMarkers('الحلقة 3');
      expect(e1.episode, 1);
      expect(e3.episode, 3);
      expect(e1.episode, isNot(e3.episode));
    });

    test('builds a mirror search query from a watch title', () {
      expect(
        MirrorStreamService.searchTitleFrom(
          'مسلسل Melania: The Series الموسم الاول – الحلقة 1',
        ),
        'مسلسل Melania: The Series',
      );
      expect(
        MirrorStreamService.searchTitleFrom('فيلم Melania 2026 مترجم'),
        'فيلم Melania 2026',
      );
    });
  });

  group('MirrorStreamService - live resolution', () {
    // The mirror host sits behind a Cloudflare managed challenge: a plain HTTP
    // client is either served normally or answered with "Just a moment…" (403)
    // depending on the network the app is running from. These tests therefore
    // assert the *contract* — either real qualities, or a clean null that lets
    // playback fall back to faselplus.ac — and print what happened.
    test(
      'resolves Melania episode 1 or degrades to a clean null',
      () async {
        final qualities = await MirrorStreamService().resolveQualities(
          title: 'مسلسل Melania: The Series',
          isSeries: true,
          seasonNumber: 1,
          episodeNumber: 1,
        );

        if (qualities == null) {
          // ignore: avoid_print
          print(
            'SKIP: mirror unavailable from this network (challenge/offline)',
          );
          return;
        }

        expect(qualities.keys, contains('auto'));
        expect(qualities.keys, contains('1080p'));
        for (final url in qualities.values) {
          expect(url, startsWith('https://'));
          expect(url, contains('.m3u8'));
        }
        // Never emit client-bound signed CDN URLs into CI/test logs.
        // ignore: avoid_print
        print('LIVE QUALITY LABELS: ${qualities.keys.join(', ')}');
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      'resolves The Mentalist season 1 episode 2 and extracts HLS qualities',
      () async {
        final qualities = await MirrorStreamService().resolveQualities(
          title: 'The Mentalist',
          isSeries: true,
          seasonNumber: 1,
          episodeNumber: 2,
        );

        if (qualities == null) {
          // The mirror may challenge this network; the resolver must degrade
          // cleanly rather than return a malformed link or throw.
          // ignore: avoid_print
          print('SKIP: FaselHD mirror unavailable from this network');
          return;
        }

        expect(qualities.keys, containsAll(['auto', '1080p', '720p', '360p']));
        for (final url in qualities.values) {
          expect(Uri.tryParse(url)?.scheme, 'https');
          expect(url, contains('.m3u8'));
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      'scrapes per-season view counts for The Mentalist or degrades cleanly',
      () async {
        final counts = await MirrorStreamService().fetchSeasonViewCounts(
          'The Mentalist',
        );
        if (counts.isEmpty) {
          // FaselHD may challenge automated HTTP clients from this network.
          // ignore: avoid_print
          print('SKIP: FaselHD season metadata unavailable from this network');
          return;
        }

        expect(counts[1], greaterThan(0));
        expect(counts.keys, containsAll([1, 2, 3, 4, 5, 6, 7]));
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      'resolves a movie page or degrades to a clean null',
      () async {
        final qualities = await MirrorStreamService().resolveQualities(
          title: 'فيلم Melania 2026 مترجم',
          isSeries: false,
        );
        if (qualities == null) {
          // ignore: avoid_print
          print(
            'SKIP: mirror unavailable from this network (challenge/offline)',
          );
          return;
        }
        expect(qualities, isNotEmpty);
        // Never emit client-bound signed CDN URLs into CI/test logs.
        // ignore: avoid_print
        print('LIVE MOVIE QUALITY LABELS: ${qualities.keys.join(', ')}');
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });
}
