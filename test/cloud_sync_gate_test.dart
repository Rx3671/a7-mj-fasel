import 'package:flutter_test/flutter_test.dart';

import 'package:fasel_plus/services/cloud_account.dart';

/// The manual "sync with account" button only runs when there is something new;
/// with no Firebase/state to compare against it must allow the attempt.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an unknown sync state asks for a sync', () async {
    expect(await CloudAccount.instance.hasUnsyncedLocalChanges(), isTrue);
  });
}
