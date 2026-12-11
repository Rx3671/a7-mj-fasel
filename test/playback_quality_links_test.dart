import 'package:fasel_plus/core/models/watch_data.dart';
import 'package:fasel_plus/features/player/playback_quality_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PlaybackQualityLinks', () {
    test(
      'normalizes auto and qualities, filtering private and empty entries',
      () {
        final session = PlaybackQualityLinks();
        final generation = session.reset();
        expect(
          session.update(
            WatchPageData(
              streamUrl: ' https://cdn.example/master ',
              streamReferer: ' https://site.example/watch ',
              qualities: const {
                'auto': 'https://cdn.example/old-master',
                'تلقائي': 'https://cdn.example/alias',
                ' 1080p ': ' https://cdn.example/1080 ',
                '720p': '  ',
                '_internal': 'https://cdn.example/private',
                ' _private ': 'https://cdn.example/hidden',
                ' ': 'https://cdn.example/unlabelled',
              },
            ),
            generation: generation,
          ),
          isTrue,
        );
        expect(session.options, {
          'تلقائي': 'https://cdn.example/master',
          '1080p': 'https://cdn.example/1080',
        });
        expect(session.urlFor('auto'), session.autoUrl);
        expect(session.urlFor(' 1080p '), 'https://cdn.example/1080');
        expect(session.referer, 'https://site.example/watch');
        expect(session.hasSpecificQualities, isTrue);
        expect(
          () => session.options['720p'] = 'changed',
          throwsUnsupportedError,
        );
      },
    );

    test(
      'new item clears links and referer without sharing across instances',
      () {
        final session = PlaybackQualityLinks();
        final generation = session.reset();
        session.update(
          WatchPageData(
            streamUrl: 'https://cdn.example/old',
            streamReferer: 'old',
          ),
          generation: generation,
        );
        expect(PlaybackQualityLinks().hasOptions, isFalse);
        expect(session.hasOptions, isTrue);
        expect(session.hasSpecificQualities, isFalse);

        final nextGeneration = session.reset();
        expect(nextGeneration, greaterThan(generation));
        expect(session.options, isEmpty);
        expect(session.autoUrl, isNull);
        expect(session.referer, isNull);
        expect(session.hasOptions, isFalse);
      },
    );

    test('stale discovery or renewal cannot replace links from new item', () {
      final session = PlaybackQualityLinks();
      final staleGeneration = session.reset();
      final currentGeneration = session.reset();
      expect(
        session.update(
          WatchPageData(streamUrl: 'https://cdn.example/current'),
          generation: currentGeneration,
        ),
        isTrue,
      );
      expect(
        session.update(
          WatchPageData(streamUrl: 'https://cdn.example/stale'),
          generation: staleGeneration,
        ),
        isFalse,
      );
      expect(session.autoUrl, 'https://cdn.example/current');
    });

    test('latest usable remint replaces rather than merges signed links', () {
      final session = PlaybackQualityLinks();
      final generation = session.reset();
      session.update(
        WatchPageData(
          streamReferer: 'https://site.example/old',
          qualities: const {
            'auto': 'https://cdn.example/old-master?sig=old',
            '1080p': 'https://cdn.example/1080?sig=old',
          },
        ),
        generation: generation,
      );
      expect(
        session.update(
          WatchPageData(
            streamReferer: 'https://site.example/new',
            qualities: const {'720p': 'https://cdn.example/720?sig=new'},
          ),
          generation: generation,
        ),
        isTrue,
      );
      expect(session.options, {
        'تلقائي': 'https://cdn.example/720?sig=new',
        '720p': 'https://cdn.example/720?sig=new',
      });
      expect(session.urlFor('1080p'), isNull);
      expect(session.referer, 'https://site.example/new');
    });

    test('aged or clock-shifted signed links require a fresh remint', () {
      final session = PlaybackQualityLinks();
      final generation = session.reset();
      final minted = DateTime.utc(2026, 12, 1, 10);
      session.update(
        WatchPageData(streamUrl: 'https://cdn.example/signed'),
        generation: generation,
        resolvedAt: minted,
      );
      expect(session.isStale(minted.add(const Duration(hours: 4))), isFalse);
      expect(session.isStale(minted.add(PlaybackQualityLinks.maxAge)), isTrue);
      expect(
        session.isStale(minted.subtract(const Duration(minutes: 1))),
        isTrue,
      );
      final renewed = DateTime.utc(2026, 12, 1, 15);
      session.update(
        WatchPageData(streamUrl: 'https://cdn.example/renewed'),
        generation: generation,
        resolvedAt: renewed,
      );
      expect(session.isStale(renewed), isFalse);
      session.reset();
      expect(session.isStale(renewed), isTrue);
    });

    test('metadata-only update preserves original URLs and referer', () {
      final session = PlaybackQualityLinks();
      final generation = session.reset();
      session.update(
        WatchPageData(
          streamUrl: 'https://cdn.example/original?sig=one',
          streamReferer: 'https://site.example/original',
          qualities: const {'1080p': 'https://cdn.example/1080?sig=one'},
        ),
        generation: generation,
      );
      final original = session.options;
      expect(
        session.update(
          WatchPageData(
            title: 'Episode metadata',
            streamUrl: '  ',
            streamReferer: 'https://site.example/metadata',
            qualities: const {'_source': 'private', '720p': '   '},
          ),
          generation: generation,
        ),
        isFalse,
      );
      expect(session.options, same(original));
      expect(session.referer, 'https://site.example/original');
    });
  });
}
