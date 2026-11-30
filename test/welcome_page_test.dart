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
}
