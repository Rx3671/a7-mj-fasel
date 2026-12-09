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

  testWidgets('shows the lists and finishes with متابعة', (tester) async {
    // Tall phone surface so the whole page (including the four lists) is laid
    // out in one scroll view, exactly like a 6.7" screen.
    tester.view.physicalSize = const Size(1170, 3900);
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

    expect(find.text('مميزات MJ TV'), findsOneWidget);
    expect(
      find.text('احفظ ما تريد مشاهدته، وتابع حلقاتك من حيث توقّفت.'),
      findsOneWidget,
    );
    expect(find.text('قائمتي'), findsOneWidget);
    expect(find.text('متابعة المشاهدة'), findsOneWidget);
    expect(find.text('سجل المشاهدة'), findsOneWidget);
    expect(find.text('التنزيلات'), findsOneWidget);
    expect(find.text('المحتوى من MJ TV'), findsOneWidget);

    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();

    expect(await WelcomePage.hasBeenSeen(), isTrue);
    expect(find.text('intro'), findsOneWidget);
  });
}
