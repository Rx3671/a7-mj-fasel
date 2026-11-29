import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/store_license_guard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('targets the A7 store bundle id', () {
    expect(StoreLicenseGuard.storeBundleId, 'com.a77.ahmed.a7');
  });

  test('store link is the A7 store', () {
    expect(StoreLicenseGuard.storeUrl, 'https://www.a7pluses.com/');
  });

  test('bypass preference always allows', () async {
    SharedPreferences.setMockInitialValues({
      StoreLicenseGuard.bypassKey: true,
      StoreLicenseGuard.forceLockKey: true,
    });
    expect(await StoreLicenseGuard.check(), StoreLicense.installed);
  });

  test('force preference shows the lock, for previewing it', () async {
    SharedPreferences.setMockInitialValues({
      StoreLicenseGuard.forceLockKey: true,
    });
    expect(await StoreLicenseGuard.check(), StoreLicense.notInstalled);
  });

  test('an unanswerable platform never locks the app', () async {
    // The test host is desktop: no package probe, so the guard must allow
    // rather than block a paying customer it cannot verify.
    final state = await StoreLicenseGuard.check();
    expect(
      state,
      anyOf(StoreLicense.unverifiable, StoreLicense.installed),
      reason: 'desktop cannot verify, and must not block',
    );
  });
}
