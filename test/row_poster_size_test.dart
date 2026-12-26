import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/widgets/responsive_widgets.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/landscape_poster_art.dart';
import 'package:fasel_plus/core/widgets/shared_movie_card.dart';
import 'package:fasel_plus/services/fasel_service.dart';

class _UnusedFaselService extends Fake implements FaselService {}

/// Home rows and the browse grid are deliberately different sizes: rows are
/// wider and shorter, browse keeps the artwork ratio. Explore must not change.
void main() {
  testWidgets('row card is wider and shorter than a browse card', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    late double rowW, rowH, browseW, browseH;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            rowW = AppSizes.rowPosterWidth(context);
            rowH = AppSizes.rowPosterHeight(context);
            browseW = AppSizes.posterWidth(context);
            browseH = AppSizes.posterHeight(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(rowW, greaterThan(browseW), reason: 'rows are wider');
    expect(rowH, lessThan(browseH), reason: 'rows are shorter');

    // Same ratio maths, both correct.
    expect(rowH, closeTo(rowW / AppSizes.rowPosterAspectRatio, 0.01));
    expect(browseH, closeTo(browseW / AppSizes.posterAspectRatio, 0.01));
  });

  testWidgets('PosterCard honours the ratio it is given', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    Future<Size> render(double ratio) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 120,
              child: PosterCard(imageUrl: '', title: 'x', ratio: ratio),
            ),
          ),
        ),
      );
      return tester.getSize(find.byType(PosterCard));
    }

    final browse = await render(AppSizes.posterAspectRatio);
    final row = await render(AppSizes.rowPosterAspectRatio);

    expect(browse.width, 120);
    expect(row.width, 120);
    expect(row.height, lessThan(browse.height), reason: 'row frame is shorter');
    expect(row.height, closeTo(120 / AppSizes.rowPosterAspectRatio, 0.5));
  });

  testWidgets('Shooflive has a genuinely horizontal 16:9 card', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 120,
            child: PosterCard(
              imageUrl: '',
              title: 'Shooflive',
              landscapeArtwork: true,
            ),
          ),
        ),
      ),
    );
    expect(find.byType(LandscapePosterArt), findsOneWidget);
    final images = tester.widgetList<AppCachedImage>(
      find.byType(AppCachedImage),
    );
    expect(images, hasLength(1));
    expect(images.single.fit, BoxFit.fill);
    final size = tester.getSize(find.byType(PosterCard));
    expect(size.width, 120);
    expect(size.height, closeTo(120 / PosterCard.landscapeAspectRatio, 0.01));
  });

  testWidgets('Shooflive SharedMovieCard fills its landscape art', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SharedMovieCard(
            movie: Movie(
              title: 'Short series',
              imageUrl: '',
              contentUrl: 'https://shooflive.watch/series/short/',
              source: ContentSource.shooflive,
            ),
            service: _UnusedFaselService(),
            customWidth: 150,
          ),
        ),
      ),
    );

    final art = tester.widget<LandscapePosterArt>(
      find.byType(LandscapePosterArt),
    );
    expect(art.fit, BoxFit.fill);
    final card = tester.getSize(find.byType(PosterCard));
    expect(card.width, 150);
    expect(card.height, closeTo(card.width * 9 / 16, 0.1));
  });

  testWidgets('390dp Shooflive home row is slightly larger', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late double width;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            width = AppSizes.rowPosterWidth(context) * 1.15;
            return Center(
              child: SizedBox(
                width: width,
                child: const PosterCard(
                  imageUrl: '',
                  title: 'Shooflive',
                  landscapeArtwork: true,
                ),
              ),
            );
          },
        ),
      ),
    );
    expect(width, inInclusiveRange(152, 162));
    final card = tester.getSize(find.byType(PosterCard));
    expect(card.height, closeTo(card.width * 9 / 16, 0.1));
  });

  testWidgets('390dp Shooflive grid has two compact horizontal columns', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PosterGridSection(
            items: [
              PosterGridItem(
                imageUrl: '',
                title: 'one',
                landscapeArtwork: true,
              ),
              PosterGridItem(
                imageUrl: '',
                title: 'two',
                landscapeArtwork: true,
              ),
            ],
          ),
        ),
      ),
    );
    final grid = tester.widget<GridView>(find.byType(GridView));
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 2);
    final card = tester.getSize(find.byType(PosterCard).first);
    expect(card.width, lessThanOrEqualTo(175));
    expect(card.height, closeTo(card.width * 9 / 16, 0.1));
  });
}
