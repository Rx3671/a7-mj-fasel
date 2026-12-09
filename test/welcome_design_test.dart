import 'dart:io';
import 'dart:ui' as ui;

import 'package:fasel_plus/features/profile/welcome_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final entry in {
      'ThmanyahSans': 'assets/fonts/thmanyah_sans/thmanyahsans-Regular.otf',
      'packages/cupertino_icons/CupertinoIcons':
          'packages/cupertino_icons/assets/CupertinoIcons.ttf',
    }.entries) {
      final loader = FontLoader(entry.key)
        ..addFont(rootBundle.load(entry.value));
      await loader.load();
    }
  });

  for (final fixture in [
    (name: 'compact', size: const Size(390, 844), scale: 1.0),
    (name: 'wide', size: const Size(1100, 900), scale: 1.0),
    (name: 'large-text', size: const Size(360, 800), scale: 1.6),
  ]) {
    testWidgets('welcome ${fixture.name} stays readable and actionable', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = fixture.size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(fixture.scale)),
            child: child!,
          ),
          home: RepaintBoundary(key: boundaryKey, child: const WelcomePage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('مميزات MJ TV'), findsOneWidget);
      expect(find.text('معاينة توضيحية للواجهة'), findsNothing);
      expect(find.text('رحلة إلى الشمال'), findsNothing);
      expect(find.text('أيام المدينة'), findsNothing);
      expect(find.text('أيام المدينة · الحلقة ٣'), findsNothing);
      for (final title in [
        'قائمتي',
        'متابعة المشاهدة',
        'سجل المشاهدة',
        'التنزيلات',
      ]) {
        expect(find.text(title), findsOneWidget);
      }
      expect(find.text('متابعة').hitTestable(), findsOneWidget);
      if (const bool.fromEnvironment('EXPORT_WELCOME_ARTWORK')) {
        await tester.runAsync(() async {
          final boundary =
              boundaryKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final directory = Directory('artifacts/welcome')
            ..createSync(recursive: true);
          await File(
            '${directory.path}/after-${fixture.name}.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      final semantics = tester.ensureSemantics();
      try {
        for (final title in [
          'قائمتي',
          'متابعة المشاهدة',
          'سجل المشاهدة',
          'التنزيلات',
        ]) {
          await tester.ensureVisible(find.text(title));
          await tester.pumpAndSettle();
          expect(find.text(title).hitTestable(), findsOneWidget);
          expect(tester.getSemantics(find.text(title)).label, contains(title));
        }
      } finally {
        semantics.dispose();
      }
      expect(find.text('متابعة').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
