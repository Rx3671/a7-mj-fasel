import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fasel_plus/core/extensions/layout_extension.dart';
import 'package:fasel_plus/core/widgets/content_column.dart';

/// Tablet support: content must be centred and capped, and must never overflow
/// the viewport at the sizes a tablet actually reports.
void main() {
  Future<({double contentWidth, double viewport})> layoutAt(
    WidgetTester tester,
    Size size, {
    double? maxWidth,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ContentColumn(
            maxWidth: maxWidth,
            child: Builder(
              builder: (context) {
                return const SizedBox(key: Key('probe'), width: double.infinity, height: 10);
              },
            ),
          ),
        ),
      ),
    );
    final columnSize = tester.getSize(find.byKey(const Key('probe')));
    return (contentWidth: columnSize.width, viewport: size.width);
  }

  testWidgets('phone keeps the full width', (tester) async {
    final r = await layoutAt(tester, const Size(390, 844));
    expect(r.contentWidth, 390);
  });

  testWidgets('tablet portrait is constrained to a readable column',
      (tester) async {
    final r = await layoutAt(tester, const Size(768, 1024));
    expect(r.contentWidth, lessThanOrEqualTo(760));
    expect(r.contentWidth, greaterThan(600));
  });

  testWidgets('tablet landscape stays within its cap', (tester) async {
    final r = await layoutAt(tester, const Size(1024, 768));
    expect(r.contentWidth, lessThanOrEqualTo(1024));
  });

  testWidgets('desktop is capped', (tester) async {
    final r = await layoutAt(tester, const Size(1440, 900));
    expect(r.contentWidth, lessThanOrEqualTo(1400));
  });

  testWidgets('explicit maxWidth wins for narrow content', (tester) async {
    final r = await layoutAt(tester, const Size(1024, 768), maxWidth: 720);
    expect(r.contentWidth, 720);
  });

  testWidgets('maxContentWidth tiers are ordered', (tester) async {
    for (final entry in <double, double>{
      390: double.infinity,
      768: 760,
      1024: 1100,
      1500: 1400,
      2000: 1800,
    }.entries) {
      tester.view.physicalSize = Size(entry.key, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late double cap;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              cap = context.maxContentWidth;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(cap, entry.value, reason: 'width ${entry.key}');
    }
  });
}
