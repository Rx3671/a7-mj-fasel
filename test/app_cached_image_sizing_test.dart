import 'package:cached_network_image/cached_network_image.dart';
import 'package:fasel_plus/core/widgets/adaptive_poster.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('bounded grid image decodes at the actual high-DPI width', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 3.5;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 111.2,
            height: 160,
            child: AppCachedImage(imageUrl: 'https://example.com/grid.jpg'),
          ),
        ),
      ),
    );

    expect(
      tester
          .widget<CachedNetworkImage>(find.byType(CachedNetworkImage))
          .memCacheWidth,
      390,
    );
  });

  testWidgets('explicit width is capped by bounds before applying DPR', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 100,
            height: 150,
            child: AppCachedImage(
              imageUrl: 'https://example.com/explicit.jpg',
              width: 140,
            ),
          ),
        ),
      ),
    );

    expect(
      tester
          .widget<CachedNetworkImage>(find.byType(CachedNetworkImage))
          .memCacheWidth,
      300,
    );
  });

  testWidgets('infinite requested width uses finite layout bounds', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 4;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 125,
            height: 160,
            child: AppCachedImage(
              imageUrl: 'https://example.com/backdrop.jpg',
              width: double.infinity,
            ),
          ),
        ),
      ),
    );

    expect(
      tester
          .widget<CachedNetworkImage>(find.byType(CachedNetworkImage))
          .memCacheWidth,
      500,
    );
  });

  testWidgets('ShoofLive posters carry a same-origin referrer', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 140,
            height: 200,
            child: AppCachedImage(
              imageUrl: 'https://ds1.shooflive.cfd/uploads/poster.webp',
            ),
          ),
        ),
      ),
    );

    final image = tester.widget<CachedNetworkImage>(
      find.byType(CachedNetworkImage),
    );
    expect(image.httpHeaders, {'Referer': 'https://ds1.shooflive.cfd/'});
  });

  testWidgets('non-ShoofLive image requests do not get a source referrer', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 140,
            height: 200,
            child: AppCachedImage(imageUrl: 'https://example.com/poster.webp'),
          ),
        ),
      ),
    );

    final image = tester.widget<CachedNetworkImage>(
      find.byType(CachedNetworkImage),
    );
    expect(image.httpHeaders, isNull);
  });

  testWidgets('adaptive poster passes its artwork dimensions to image', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: AdaptivePoster(
            imageUrl: 'https://example.com/adaptive.jpg',
            title: '',
            customWidth: 120,
            customHeight: 180,
            onTap: () {},
          ),
        ),
      ),
    );

    final image = tester.widget<AppCachedImage>(find.byType(AppCachedImage));
    expect(image.width, 120);
    expect(image.height, 180);
    expect(
      tester
          .widget<CachedNetworkImage>(find.byType(CachedNetworkImage))
          .memCacheWidth,
      354, // 118 logical artwork pixels after the poster's 1px borders.
    );
  });
}
