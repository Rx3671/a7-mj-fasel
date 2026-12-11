import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/local_account_store.dart';

/// The sign-up gate: an account exists, but it may not open the app until a
/// subscription code was redeemed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> accountJson({bool? activated}) => {
    'email': 'viewer@example.com',
    'name': 'MJ',
    'createdAt': DateTime(2026, 1, 2).toIso8601String(),
    'avatar': '',
    'activated': ?activated,
  };

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  test('accounts written before the flag stay activated', () async {
    SharedPreferences.setMockInitialValues({
      'local_account': jsonEncode(accountJson()),
    });
    final account = await LocalAccountStore.current();
    expect(account, isNotNull);
    expect(account!.activated, isTrue);
    expect(await LocalAccountStore.needsActivation(), isFalse);
  });

  test('a fresh sign-up is pending until the code is redeemed', () async {
    SharedPreferences.setMockInitialValues({
      'local_account': jsonEncode(accountJson(activated: false)),
    });
    expect(await LocalAccountStore.needsActivation(), isTrue);

    await LocalAccountStore.markActivated();

    final account = await LocalAccountStore.current();
    expect(account!.activated, isTrue);
    expect(await LocalAccountStore.needsActivation(), isFalse);
  });

  test('activation keeps the profile and is idempotent', () async {
    SharedPreferences.setMockInitialValues({
      'local_account': jsonEncode(accountJson(activated: false)),
    });
    await LocalAccountStore.markActivated();
    await LocalAccountStore.markActivated();

    final account = await LocalAccountStore.current();
    expect(account!.email, 'viewer@example.com');
    expect(account.name, 'MJ');
    expect(account.avatarUrl, '');
    expect(account.activated, isTrue);
  });

  test('no account means nothing to activate', () async {
    expect(await LocalAccountStore.needsActivation(), isFalse);
    await LocalAccountStore.markActivated();
    expect(await LocalAccountStore.current(), isNull);
  });
}
