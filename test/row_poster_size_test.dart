import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/widgets/responsive_widgets.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';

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

  testWidgets('wide cover alignment is applied inside portrait poster', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 120,
            child: PosterCard(
              imageUrl: '',
              title: 'Shooflive',
              imageAlignment: Alignment.centerLeft,
            ),
          ),
        ),
      ),
    );
    expect(
      tester.widget<AppCachedImage>(find.byType(AppCachedImage)).alignment,
      Alignment.centerLeft,
    );
  });
}
