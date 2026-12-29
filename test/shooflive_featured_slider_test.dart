import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/shooflive_service.dart';

void main() {
  group('Shooflive homepage hero scraping', () {
    final pageUri = Uri.parse('https://d7.shooflive.cfd/');
    const html = '''
      <div class="slx-stage">
        <article class="slx-slide slx-side-right slx-has-mobile-image is-active">
          <picture class="slx-picture">
            <source media="(max-width:767px)" srcset="https://d7.shooflive.cfd/wp-content/uploads/2026/12/eshref-tek-mobile.webp">
            <source media="(min-width:768px)" srcset="https://d7.shooflive.cfd/wp-content/uploads/2026/12/eshref-tek-desktop-right.webp">
            <img class="slx-bg" src="data:image/gif;base64,invalid">
          </picture>
          <div class="slx-copy">
            <img class="slx-work-logo" src="https://d7.shooflive.cfd/wp-content/uploads/2026/12/eshref-tek-logo-ar.png" alt="">
            <div class="slx-tagline">حين يقترب الحب، تصبح الحقيقة أخطر من العدو.</div>
            <div class="slx-synopsis slx-desktop-only">لقاء مفاجئ يقود أشرف إلى قلب الخطر، حيث يهدد حبه لنيسان نفوذه في عالم الجريمة.</div>
            <div class="slx-meta slx-desktop-only">2026 <span>•</span> تركي <span>•</span> دراما <span>•</span> جريمة</div>
            <a class="slx-watch" href="https://d7.shooflive.cfd/series/%d9%85%d8%b3%d9%84%d8%b3%d9%84-%d8%a3%d8%b4%d8%b1%d9%81-%d8%aa%d9%8a%d9%83/" aria-label="شاهد الآن"><span>شاهد الآن</span></a>
          </div>
        </article>
        <article class="slx-slide slx-side-right slx-has-mobile-image">
          <picture class="slx-picture">
            <source media="(max-width:767px)" data-srcset="https://d7.shooflive.cfd/wp-content/uploads/2026/10/kurtlar-vadisi-mobile.webp">
            <source media="(min-width:768px)" data-srcset="https://d7.shooflive.cfd/wp-content/uploads/2026/10/kurtlar-vadisi-desktop.webp">
          </picture>
          <div class="slx-copy">
            <div class="slx-tagline">وسط الخطر والمؤامرات.. تبدأ أسطورة بولات علمدار.</div>
            <div class="slx-meta slx-desktop-only">جريمة <span>•</span> أكشن <span>•</span> دراما</div>
            <a class="slx-watch" href="https://d7.shooflive.cfd/series/%d9%85%d8%b3%d9%84%d8%b3%d9%84-%d9%88%d8%a7%d8%af%d9%8a-%d8%a7%d9%84%d8%b0%d8%a6%d8%a7%d8%a8/" aria-label="شاهد الآن"><span>شاهد الآن</span></a>
          </div>
        </article>
        <article class="slx-slide slx-side-right">
          <picture class="slx-picture">
            <source media="(min-width:768px)" data-srcset="https://d7.shooflive.cfd/wp-content/uploads/2026/02/mehmed-desktop.webp">
          </picture>
          <div class="slx-copy">
            <div class="slx-tagline">الفتح مستمر .. والتاريخ يُكتب من جديد.</div>
            <a class="slx-watch" href="https://d7.shooflive.cfd/series/%d9%85%d8%b3%d9%84%d8%b3%d9%84-%d9%85%d8%ad%d9%85%d8%af-%d8%a7%d9%84%d9%81%d8%a7%d8%aa%d8%ad-%d8%b3%d9%84%d8%b7%d8%a7%d9%86-%d8%a7%d9%84%d9%81%d8%aa%d9%88%d8%ad%d8%a7%d8%aa/" aria-label="شاهد الآن"><span>شاهد الآن</span></a>
          </div>
        </article>
        <article class="slx-slide slx-side-right">
          <picture class="slx-picture">
            <source media="(min-width:768px)" data-srcset="https://d7.shooflive.cfd/wp-content/uploads/2026/08/istanbul-desktop.webp">
          </picture>
          <div class="slx-copy">
            <div class="slx-tagline">حين تنقلب الموازين .. تصبح إسطنبول ساحة للمفاجآت</div>
            <a class="slx-watch" href="https://d7.shooflive.cfd/series/%d9%85%d8%b3%d9%84%d8%b3%d9%84-%d8%a5%d8%b3%d8%b7%d9%86%d8%a8%d9%88%d9%84-%d8%b1%d8%a3%d8%b3%d8%a7%d9%8b-%d8%b9%d9%84%d9%89-%d8%b9%d9%82%d8%a8/" aria-label="شاهد الآن"><span>شاهد الآن</span></a>
          </div>
        </article>
        <article class="slx-slide slx-side-right">
          <picture class="slx-picture">
            <source media="(min-width:768px)" data-srcset="https://d7.shooflive.cfd/wp-content/uploads/2026/08/ongoru-desktop.webp">
          </picture>
          <div class="slx-copy">
            <div class="slx-work-logo">Ongoru</div>
            <div class="slx-tagline">حين يكشف الحلم المستقبل .. يصبح أخطر من القدر.</div>
            <div class="slx-meta slx-desktop-only">2026 <span>•</span> تركي <span>•</span> غموض</div>
            <a class="slx-watch" href="https://d7.shooflive.cfd/movies/%d9%81%d9%8a%d9%84%d9%85-ongoru-%d9%85%d8%aa%d8%b1%d8%ac%d9%85/" aria-label="شاهد الآن"><span>شاهد الآن</span></a>
          </div>
        </article>
        <article class="slx-slide slx-side-right">
          <picture class="slx-picture">
            <source media="(min-width:768px)" data-srcset="https://d7.shooflive.cfd/wp-content/uploads/2026/09/asad-desktop.webp">
          </picture>
          <div class="slx-copy">
            <div class="slx-tagline">الثأر لا ينام .. والأسد لا ينسى</div>
            <a class="slx-watch" href="https://d7.shooflive.cfd/movies/%d9%81%d9%8a%d9%84%d9%85-%d8%a3%d8%b3%d8%af-2026-%d9%83%d8%a7%d9%85%d9%84/" aria-label="شاهد الآن"><span>شاهد الآن</span></a>
          </div>
        </article>
      </div>
    ''';

    test('extracts deferred data-srcset art for all six slides', () {
      final cards = ShoofliveService.parseHomeFeaturedContent(
        html,
        pageUri: pageUri,
      );

      // Shooflive currently publishes six homepage hero slides. Keep the
      // fixture multi-item so the app cannot regress to only Ashraf Tik.
      expect(cards, hasLength(6));
      expect(cards.map((item) => item.contentType).toList(), [
        'tv',
        'tv',
        'tv',
        'tv',
        'movies',
        'movies',
      ]);
      final card = cards.first;
      final secondCard = cards[1];
      final movie = cards[4];
      final finalMovie = cards.last;
      expect(card.title, 'مسلسل أشرف تيك');
      expect(card.source, ContentSource.shooflive);
      expect(card.contentType, 'tv');
      expect(card.backdropUrl, contains('eshref-tek-desktop-right.webp'));
      expect(card.mobileBackdropUrl, contains('eshref-tek-mobile.webp'));
      expect(secondCard.backdropUrl, contains('kurtlar-vadisi-desktop.webp'));
      expect(
        secondCard.mobileBackdropUrl,
        contains('kurtlar-vadisi-mobile.webp'),
      );
      expect(cards[2].backdropUrl, contains('mehmed-desktop.webp'));
      expect(cards[3].backdropUrl, contains('istanbul-desktop.webp'));
      expect(card.logoUrl, contains('eshref-tek-logo-ar.png'));
      expect(card.tagline, 'حين يقترب الحب، تصبح الحقيقة أخطر من العدو.');
      expect(
        card.description,
        'لقاء مفاجئ يقود أشرف إلى قلب الخطر، حيث يهدد حبه لنيسان نفوذه في عالم الجريمة.',
      );
      expect(card.year, '2026');
      expect(card.countries, ['تركي']);
      expect(card.genres, ['دراما', 'جريمة']);
      expect(card.watchButtonLabel, 'شاهد الآن');
      expect(card.contentUrl, contains('/series/'));
      expect(card.watchUrl, card.contentUrl);
      expect(movie.source, ContentSource.shooflive);
      expect(movie.contentType, 'movies');
      expect(movie.title, contains('ongoru'));
      expect(movie.contentUrl, contains('/movies/'));
      expect(finalMovie.source, ContentSource.shooflive);
      expect(finalMovie.contentType, 'movies');
      expect(finalMovie.title, contains('أسد'));
    });

    test(
      'parses current ds1 homepage cards after the slide markup changed',
      () {
        const currentPage = 'https://ds1.shooflive.cfd/';
        const currentHtml = '''
        <section class="sl-show">
          <article class="sl-txt on">
            <h2></h2>
            <img src="/uploads/slides/current-home.webp">
            <p class="sl-tag">وسم العرض</p>
            <p class="sl-syn">وصف من قالب الصفحة الحالي.</p>
            <div class="sl-bt">
              <a class="sl-play" href="/series/current-home-card/">
                شاهد الآن
              </a>
            </div>
          </article>
        </section>
      ''';

        final cards = ShoofliveService.parseHomeFeaturedContent(
          currentHtml,
          pageUri: Uri.parse(currentPage),
        );

        expect(cards, hasLength(1));
        expect(cards.single.title, 'current home card');
        expect(
          cards.single.backdropUrl,
          '${Uri.parse(currentPage).origin}/uploads/slides/current-home.webp',
        );
        expect(cards.single.description, 'وصف من قالب الصفحة الحالي.');
        expect(cards.single.tagline, 'وسم العرض');
        expect(cards.single.watchButtonLabel, 'شاهد الآن');
        expect(cards.single.source, ContentSource.shooflive);
      },
    );

    test('matches current slide facts and artwork to its ShoofLive poster', () {
      const currentHtml = '''
        <section class="sl-show" id="sl-show">
          <picture class="sl-pic sl-w15174">
            <source media="(min-width:768px)"
              data-srcset="/uploads/slides/hero-desktop.webp 1x">
            <source media="(max-width:767px)"
              data-srcset="/uploads/slides/hero-mobile.webp 1x">
          </picture>
          <div class="sl-side">
            <article class="sl-txt on">
              <h2><img src="/uploads/slides/title-art.webp"
                alt="مسلسل أشرف تيك"></h2>
              <ul class="sl-facts">
                <li>2026</li><li>تركي</li><li>دراما</li><li>جريمة</li>
              </ul>
              <p class="sl-tag">حين يقترب الحب.</p>
              <p class="sl-syn">لقاء مفاجئ يقود أشرف إلى قلب الخطر.</p>
              <div class="sl-bt">
                <a class="sl-play" href="/series/ashraf-tek/">شاهد الآن</a>
                <button data-kz-save="15174">قائمتي</button>
              </div>
            </article>
          </div>
        </section>
      ''';

      final featured = ShoofliveService.parseHomeFeaturedContent(
        currentHtml,
        pageUri: Uri.parse('https://ds1.shooflive.cfd/'),
      );

      expect(featured, hasLength(1));
      expect(
        featured.single.backdropUrl,
        'https://ds1.shooflive.cfd/uploads/slides/hero-desktop.webp',
      );
      expect(
        featured.single.mobileBackdropUrl,
        'https://ds1.shooflive.cfd/uploads/slides/hero-mobile.webp',
      );
      expect(
        featured.single.logoUrl,
        'https://ds1.shooflive.cfd/uploads/slides/title-art.webp',
      );
      expect(featured.single.year, '2026');
      expect(featured.single.countries, ['تركي']);
      expect(featured.single.genres, ['دراما', 'جريمة']);
      expect(
        featured.single.description,
        'لقاء مفاجئ يقود أشرف إلى قلب الخطر.',
      );
    });

    test('loads the current inert slide title logo separately from backdrop', () {
      const currentHtml = '''
        <section class="sl-show" id="sl-show">
          <picture class="sl-pic sl-w7018">
            <img data-src="https://ds1.shooflive.cfd/uploads/slides/wp-11213-w.webp?v=1797738056">
          </picture>
          <div class="sl-side">
            <article class="sl-txt" inert>
              <h2><img data-src="https://ds1.shooflive.cfd/uploads/slides/wp-11214-l.webp?v=1797738056"
                alt="مسلسل إسطنبول رأساً على عقب"></h2>
              <a class="sl-play" href="/series/istanbul/">شاهد الآن</a>
              <button data-kz-save="7018">قائمتي</button>
            </article>
          </div>
        </section>
      ''';

      final cards = ShoofliveService.parseHomeFeaturedContent(
        currentHtml,
        pageUri: Uri.parse('https://ds3.shooflive.cfd/'),
      );

      expect(cards, hasLength(1));
      expect(
        cards.single.backdropUrl,
        'https://ds3.shooflive.cfd/uploads/slides/wp-11213-w.webp?v=1797738056',
      );
      expect(
        cards.single.logoUrl,
        'https://ds3.shooflive.cfd/uploads/slides/wp-11214-l.webp?v=1797738056',
      );
    });

    test('rebinds stale worker slide artwork to the fetched worker only', () {
      const currentHtml = '''
        <div class="slx-stage">
          <article class="slx-slide">
            <picture class="slx-picture">
              <source media="(min-width:768px)"
                srcset="https://ds1.shooflive.cfd/uploads/slides/wp-11214-l.webp?v=1797738056 1x">
              <source media="(max-width:767px)"
                data-srcset="https://ds1.shooflive.cfd/uploads/slides/wp-11214-m.webp?v=1797738056 1x">
              <img alt="مسلسل إسطنبول رأساً على عقب"
                src="https://ds1.shooflive.cfd/uploads/slides/wp-11214-l.webp?v=1797738056">
            </picture>
            <img class="slx-work-logo"
              src="https://ds1.shooflive.cfd/uploads/slides/wp-11214-logo.webp?v=1797738056">
            <a class="slx-watch" href="https://ds1.shooflive.cfd/series/istanbul/">شاهد الآن</a>
          </article>
          <article class="slx-slide">
            <img alt="مسلسل إسطنبول رأساً على عقب"
              src="https://ds1.shooflive.cfd/uploads/slides/wp-11214-l.webp?v=1797738056">
            <a class="slx-watch" href="/series/istanbul-alt/">شاهد الآن</a>
          </article>
        </div>
      ''';

      final cards = ShoofliveService.parseHomeFeaturedContent(
        currentHtml,
        pageUri: Uri.parse('https://ds3.shooflive.cfd/'),
      );

      expect(cards, hasLength(2));
      expect(
        cards.first.backdropUrl,
        'https://ds3.shooflive.cfd/uploads/slides/wp-11214-l.webp?v=1797738056',
      );
      expect(
        cards.first.mobileBackdropUrl,
        'https://ds3.shooflive.cfd/uploads/slides/wp-11214-m.webp?v=1797738056',
      );
      expect(
        cards.first.logoUrl,
        'https://ds3.shooflive.cfd/uploads/slides/wp-11214-logo.webp?v=1797738056',
      );
      expect(
        cards.first.contentUrl,
        'https://ds1.shooflive.cfd/series/istanbul/',
      );
      expect(cards.last.backdropUrl, cards.first.backdropUrl);
    });

    test('does not accept non-Shooflive navigation or artwork URLs', () {
      const unsafeHtml = '''
        <div class="slx-stage">
          <article class="slx-slide">
            <picture class="slx-picture">
              <source media="(min-width:768px)" srcset="https://images.example.test/hero.webp">
            </picture>
            <a class="slx-watch" href="https://outside.example.test/series/ashraf/">شاهد الآن</a>
          </article>
        </div>
      ''';

      expect(
        ShoofliveService.parseHomeFeaturedContent(unsafeHtml, pageUri: pageUri),
        isEmpty,
      );
    });
  });
}
