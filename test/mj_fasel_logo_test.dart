import 'package:fasel_plus/core/widgets/mj_fasel_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('creative MJ mark uses rounded tile and custom monogram', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: MjFaselLogo(creativeMark: true, markRadius: 12)),
        ),
      ),
    );

    final tile = tester.widget<DecoratedBox>(find.byType(DecoratedBox));
    final decoration = tile.decoration as BoxDecoration;

    expect(decoration.borderRadius, BorderRadius.circular(12));
    expect(
      find.descendant(
        of: find.byType(DecoratedBox),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
    expect(find.byType(Image), findsNothing);
    expect(find.text('MJ TV'), findsOneWidget);
  });

  testWidgets('default logo uses the vector MJ mark', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: MjFaselLogo())),
      ),
    );

    expect(find.byType(Image), findsNothing);
    expect(
      find.descendant(
        of: find.byType(DecoratedBox),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
    expect(find.text('MJ TV'), findsOneWidget);
  });
}
