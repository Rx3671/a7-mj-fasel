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
            <source media="(max-width:767px)" srcset="https://d7.shooflive.cfd/wp-content/uploads/2026/12/ongoru-mobile.webp">
            <source media="(min-width:768px)" srcset="https://d7.shooflive.cfd/wp-content/uploads/2026/12/ongoru-desktop.webp">
          </picture>
          <div class="slx-copy">
            <img class="slx-work-logo" src="https://d7.shooflive.cfd/wp-content/uploads/2026/12/ongoru-logo.png" alt="">
            <div class="slx-tagline">حين يكشف الحلم المستقبل .. يصبح أخطر من القدر.</div>
            <div class="slx-meta slx-desktop-only">2026 <span>•</span> تركي <span>•</span> غموض</div>
            <a class="slx-watch" href="https://d7.shooflive.cfd/movies/%d9%81%d9%8a%d9%84%d9%85-ongoru-%d9%85%d8%aa%d8%b1%d8%ac%d9%85/" aria-label="شاهد الآن"><span>شاهد الآن</span></a>
          </div>
        </article>
      </div>
    ''';

    test(
      'extracts series and movie slides with responsive art and safe links',
      () {
        final cards = ShoofliveService.parseHomeFeaturedContent(
          html,
          pageUri: pageUri,
        );

        expect(cards, hasLength(2));
        final card = cards.first;
        final movie = cards.last;
        expect(card.title, 'مسلسل أشرف تيك');
        expect(card.source, ContentSource.shooflive);
        expect(card.contentType, 'tv');
        expect(card.backdropUrl, contains('eshref-tek-desktop-right.webp'));
        expect(card.mobileBackdropUrl, contains('eshref-tek-mobile.webp'));
        expect(card.logoUrl, contains('eshref-tek-logo-ar.png'));
        expect(card.tagline, 'حين يقترب الحب، تصبح الحقيقة أخطر من العدو.');
        expect(
          card.description,
          'لقاء مفاجئ يقود أشرف إلى قلب الخطر، حيث يهدد حبه لنيسان نفوذه في عالم الجريمة.',
        );
        expect(card.year, '2026');
        expect(card.genres, ['تركي', 'دراما', 'جريمة']);
        expect(card.watchButtonLabel, 'شاهد الآن');
        expect(card.contentUrl, contains('/series/'));
        expect(card.watchUrl, card.contentUrl);
        expect(movie.source, ContentSource.shooflive);
        expect(movie.contentType, 'movies');
        expect(movie.title, contains('ongoru'));
        expect(movie.contentUrl, contains('/movies/'));
      },
    );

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
