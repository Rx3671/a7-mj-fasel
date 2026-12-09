import 'dart:io';
import 'dart:ui' as ui;

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/features/profile/welcome_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await (FontLoader('ThmanyahSans')
          ..addFont(rootBundle.load('assets/fonts/thmanyah_sans/thmanyahsans-Regular.otf'))
          ..addFont(rootBundle.load('assets/fonts/thmanyah_sans/thmanyahsans-Medium.otf')))
        .load();
    await (FontLoader('packages/cupertino_icons/CupertinoIcons')
          ..addFont(rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf')))
        .load();
  });

  for (final fixture in [
    (name: 'compact', size: const Size(390, 844), scale: 1.0),
    (name: 'wide', size: const Size(1100, 900), scale: 1.0),
    (name: 'large-text', size: const Size(360, 800), scale: 1.6),
  ]) {
    testWidgets('welcome ${fixture.name} keeps content and continue reachable', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = fixture.size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const captureKey = ValueKey('welcome-capture');
      await tester.pumpWidget(RepaintBoundary(
        key: captureKey,
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, fontFamily: 'ThmanyahSans', scaffoldBackgroundColor: AppColors.background),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(fixture.scale)),
            child: child!,
          ),
          home: const WelcomePage(),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('متابعة').hitTestable(), findsOneWidget);

      // Optional requested design exports, not pixel-matching goldens. CI runs
      // only layout/behavior checks and never creates or updates image baselines.
      if (const bool.fromEnvironment('EXPORT_WELCOME_ARTWORK')) {
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(captureKey));
        final image = await boundary.toImage(pixelRatio: 2);
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await tester.runAsync(() async {
            const stage = String.fromEnvironment('WELCOME_CAPTURE_STAGE', defaultValue: 'after');
            if (stage != 'before' && stage != 'after') throw StateError('Invalid capture stage');
            final directory = Directory('artifacts/welcome');
            await directory.create(recursive: true);
            await File('${directory.path}/$stage-${fixture.name}.png').writeAsBytes(bytes!.buffer.asUint8List());
          });
        } finally {
          image.dispose();
        }
      }

      await tester.ensureVisible(find.text('التنزيلات'));
      await tester.pumpAndSettle();
      expect(find.text('التنزيلات').hitTestable(), findsOneWidget);
      expect(find.text('متابعة').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
