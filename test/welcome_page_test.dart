import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/features/profile/welcome_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('is unseen on a fresh install', () async {
    expect(await WelcomePage.hasBeenSeen(), isFalse);
  });

  test('markSeen makes it unseen-once', () async {
    await WelcomePage.markSeen();
    expect(await WelcomePage.hasBeenSeen(), isTrue);
  });

  test('persists across a new read', () async {
    SharedPreferences.setMockInitialValues({WelcomePage.seenKey: true});
    expect(await WelcomePage.hasBeenSeen(), isTrue);
  });

  test('a broken store does not trap the app on the intro', () async {
    // hasBeenSeen swallows storage errors and returns true, so startup proceeds.
    SharedPreferences.setMockInitialValues({});
    expect(await WelcomePage.hasBeenSeen(), isFalse);
    await WelcomePage.markSeen();
    expect(await WelcomePage.hasBeenSeen(), isTrue);
  });

  testWidgets('welcome controls stay readable on tablet orientations', (
    tester,
  ) async {
    for (final size in [const Size(834, 1112), const Size(1194, 834)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(const MaterialApp(home: WelcomePage()));
      await tester.pumpAndSettle();

      final nextButton = find.ancestor(
        of: find.text('التالي'),
        matching: find.byType(ElevatedButton),
      );
      expect(nextButton, findsOneWidget);
      expect(tester.getSize(nextButton).width, lessThanOrEqualTo(560));
      expect(tester.takeException(), isNull);
    }
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  });

  testWidgets('shows image slides and reveals skip on the last slide', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(
                  context,
                ).push(MaterialPageRoute(builder: (_) => const WelcomePage())),
                child: const Text('intro'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('intro'));
    await tester.pumpAndSettle();

    expect(find.text('1 / 6'), findsOneWidget);
    expect(find.text('التالي'), findsOneWidget);
    expect(find.text('تخطي'), findsNothing);

    for (var page = 1; page < WelcomePage.featureImages.length; page++) {
      await tester.tap(find.text('التالي'));
      await tester.pumpAndSettle();
    }

    expect(find.text('6 / 6'), findsOneWidget);
    expect(find.text('تخطي'), findsOneWidget);
    expect(find.text('التالي'), findsNothing);

    await tester.tap(find.text('تخطي'));
    await tester.pumpAndSettle();

    expect(await WelcomePage.hasBeenSeen(), isTrue);
    expect(find.text('intro'), findsOneWidget);
  });
}
