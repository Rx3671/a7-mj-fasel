import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fasel_plus/core/constants/app_constants.dart';

void main() {
  test('poster aspect is one shared, non-square value', () {
    expect(AppSizes.posterAspectRatio, closeTo(1 / 1.45, 0.0001));
    expect(AppSizes.posterAspectRatio, isNot(1.0));
  });

  testWidgets('height derives from the home card width', (tester) async {
    for (final width in [390.0, 768.0, 900.0, 1024.0, 1194.0, 1500.0]) {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late double cardWidth;
      late double cardHeight;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              cardWidth = AppSizes.posterWidth(context);
              cardHeight = AppSizes.posterHeight(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(
        cardHeight,
        closeTo(cardWidth / AppSizes.posterAspectRatio, 0.01),
        reason: 'width $width',
      );
      expect(cardWidth, greaterThan(0));
      expect(cardHeight, greaterThan(cardWidth), reason: 'posters are tall');
    }
  });

  testWidgets('per-row count fits the available width', (tester) async {
    for (final width in [390.0, 768.0, 834.0, 1024.0, 1194.0]) {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late int perRow;
      late double cardWidth;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              perRow = AppSizes.posterPerRow(context);
              cardWidth = AppSizes.posterWidth(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(perRow, greaterThanOrEqualTo(1));
      expect(
        perRow * cardWidth,
        lessThanOrEqualTo(width),
        reason: 'width $width must not overflow',
      );
    }
  });
}
