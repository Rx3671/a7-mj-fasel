import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/shooflive_service.dart';
import 'package:fasel_plus/features/player/shooflive_player_page.dart';

void main() {
  const base = 'https://s1.shooflive.cyou';

  group('Shooflive catalogue parser', () {
    test('keeps category series and excludes cards marked dubbed', () {
      final movies = ShoofliveService.parseTurkishSeriesPage('''
        <main>
          <article class="postEp">
            <a href="/series/sea/" title="مسلسل هذا البحر سوف يفيض">
              <div class="poster"><img data-src="/posters/sea.webp"></div>
            </a>
          </article>
          <article class="postEp">
            <a href="/series/sea-dub/" title="مسلسل هذا البحر مدبلج">
              <img src="/posters/dub.webp">
            </a>
          </article>
          <article class="postEp">
            <a href="/title/legacy/">غير مسلسل</a>
          </article>
        </main>
        ''', pageUri: Uri.parse('$base/turkish-series/'));

      expect(movies, hasLength(1));
      expect(movies.single.source, ContentSource.shooflive);
      expect(movies.single.title, 'مسلسل هذا البحر سوف يفيض');
      expect(movies.single.contentUrl, '$base/series/sea/');
      expect(movies.single.imageUrl, '$base/posters/sea.webp');
    });

    test('parses translated episodes only and builds server page URLs', () {
      final details = ShoofliveService.parseSeriesDetails('''
        <main>
          <div class="info">
            <h1>مسلسل هذا البحر سوف يفيض</h1>
            <div class="story">قصة مسلسل تركي.</div>
          </div>
          <div class="poster"><img src="/posters/sea.webp"></div>
          <article><a href="/episode/sea-43/" title="الحلقة 43 مترجمة">
            <img src="/posters/43.webp">الحلقة 43 مترجمة
          </a></article>
          <article><a href="/episode/sea-42/" title="الحلقة 42 مترجمة">
            الحلقة 42 مترجمة
          </a></article>
          <article><a href="/episode/sea-dub/" title="الحلقة 1 مدبلجة">
            الحلقة 1 مدبلجة
          </a></article>
          <article><a href="/episode/sea-44/" title="الحلقة 44 مترجمة">
            سيتم إضافة الحلقة فور نزولها
          </a></article>
        </main>
        ''', pageUri: Uri.parse('$base/series/sea/'));

      expect(details, isNotNull);
      expect(details!.source, ContentSource.shooflive);
      expect(details.title, 'مسلسل هذا البحر سوف يفيض');
      expect(details.description, 'قصة مسلسل تركي.');
      expect(details.isSeries, isTrue);
      expect(details.seasons, isEmpty);
      expect(details.episodes, hasLength(2));
      expect(details.episodes.first.source, ContentSource.shooflive);
      expect(details.episodes.first.watchUrl, '$base/episode/sea-43/servers/');
      expect(details.episodes.first.imageUrl, '$base/posters/43.webp');
      expect(details.episodes.last.watchUrl, '$base/episode/sea-42/servers/');
    });

    test('filters live-style upcoming shows and episode trailers', () {
      final catalogue = ShoofliveService.parseTurkishSeriesPage('''
        <article class="postEp"><a href="/series/active/" title="مسلسل أشرف تيك">
          <img src="https://s1.shooflive.cyou/wp-content/uploads/cover.webp">
          مسلسل أشرف تيك
        </a></article>
        <article class="postEp"><a href="/series/future/" title="مسلسل إيجدرهان">
          قريباً مسلسل إيجدرهان
        </a></article>
      ''', pageUri: Uri.parse('$base/turkish-series/'));
      expect(catalogue, hasLength(1));
      expect(catalogue.single.imageUrl, '$base/wp-content/uploads/cover.webp');

      final details = ShoofliveService.parseSeriesDetails('''
        <main><div class="info"><h1>مسلسل أشرف تيك</h1>
          <div class="story">قصة المسلسل</div></div>
          <article><a href="/episode/trailer/" title="الحلقة 2 مترجمة">
            إعلان حلقة 2 مسلسل أشرف تيك الحلقة 2 مترجمة
          </a></article>
          <article><a href="/episode/first/" title="الحلقة 1 مترجمة">
            <img data-src="/posters/first.webp"
                 src="data:image/gif;base64,placeholder">
            حلقة 1 مسلسل أشرف تيك الحلقة 1 مترجمة
          </a></article>
        </main>
      ''', pageUri: Uri.parse('$base/series/active/'));
      expect(details?.episodes, hasLength(1));
      expect(details?.episodes.single.imageUrl, '$base/posters/first.webp');
      expect(details?.episodes.single.watchUrl, '$base/episode/first/servers/');
    });

    test('rejects non-Shooflive URL hosts and non-HTTPS URLs', () {
      expect(
        ShoofliveService.isShoofliveUrl(
          Uri.parse('https://example.com/series/x'),
        ),
        isFalse,
      );
      expect(
        ShoofliveService.isShoofliveUrl(
          Uri.parse('http://s1.shooflive.cyou/series/x'),
        ),
        isFalse,
      );
      expect(
        ShoofliveService.isShoofliveUrl(
          Uri.parse('https://s1.shooflive.cyou.evil.test/series/x'),
        ),
        isFalse,
      );
      expect(
        ShoofliveService.isShoofliveUrl(
          Uri.parse('https://alt.shooflive.cyou/series/x'),
        ),
        isFalse,
      );
      expect(
        ShoofliveService.isShoofliveUrl(
          Uri.parse('https://s1.shooflive.cyou:8443/series/x'),
        ),
        isFalse,
      );
    });

    test('player navigation allows known HTTPS frames only', () {
      final episode = Uri.parse('$base/episode/sea-43/servers/');
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://s1.shooflive.cyou/episode/sea-43/servers/?serv=2'),
          episodeUri: episode,
          isMainFrame: true,
        ),
        isTrue,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://shooof.online/albaplayer/show-episode'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isTrue,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://cdnplus.sbs/video'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isTrue,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://attacker-shooof.online.example.org/'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isFalse,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('javascript:alert(1)'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isFalse,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://voe.sx/video'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isTrue,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://unknown-player.invalid/video'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isFalse,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://alt.cdnplus.sbs/video'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isFalse,
      );
      expect(
        ShooflivePlayerPage.allowsNavigation(
          Uri.parse('https://cdnplus.sbs:8443/video'),
          episodeUri: episode,
          isMainFrame: false,
        ),
        isFalse,
      );
    });
  });
}
