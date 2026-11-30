import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';
import 'package:fasel_plus/core/widgets/responsive_widgets.dart';

/// The browse layout must render a poster at exactly the home card size.
void main() {
  for (final width in [390.0, 600.0, 900.0, 1100.0, 1500.0, 2000.0]) {
    testWidgets('browse card == home card at $width', (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // Browse rows, built the way explore_page builds them.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                final gaps = context.gridSpacing;
                final perRow = AppSizes.posterPerRow(
                  context,
                  horizontalPadding: context.dp(20.0),
                  spacing: gaps,
                );
                return ListView(
                  padding: EdgeInsetsDirectional.only(
                    start: context.dp(20.0),
                    end: context.dp(20.0),
                  ),
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < perRow; i++) ...[
                          if (i > 0) SizedBox(width: gaps),
                          SizedBox(
                            width: AppSizes.posterWidth(context),
                            height: AppSizes.posterHeight(context),
                            child: const PosterCard(imageUrl: '', title: 'x'),
                          ),
                        ],
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      final browse = tester.getSize(find.byType(PosterCard).first);

      // Home row card, sized exactly as home_page sizes it.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: Builder(
                builder: (context) => SizedBox(
                  width: AppSizes.posterWidth(context),
                  height: AppSizes.posterHeight(context),
                  child: const PosterCard(imageUrl: '', title: 'x'),
                ),
              ),
            ),
          ),
        ),
      );
      final home = tester.getSize(find.byType(PosterCard).first);

      // ignore: avoid_print
      print(
        'width=$width browse=${browse.width.toStringAsFixed(1)}x'
        '${browse.height.toStringAsFixed(1)} home='
        '${home.width.toStringAsFixed(1)}x${home.height.toStringAsFixed(1)}',
      );

      expect(browse.width, closeTo(home.width, 0.01));
      expect(browse.height, closeTo(home.height, 0.01));
    });
  }
}
