import 'dart:convert';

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
    if (activated != null) 'activated': activated,
  };

  setUp(() => SharedPreferences.setMockInitialValues({}));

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

  test('a first-time Google identity is stored pending', () async {
    final error = await LocalAccountStore.mirrorGoogleAccount(
      email: 'google@example.com',
      name: 'Google Viewer',
      avatarUrl: '',
      activated: false,
    );
    expect(error, isNull);
    final account = await LocalAccountStore.current();
    expect(account!.activated, isFalse);
    expect(await LocalAccountStore.needsActivation(), isTrue);
  });

  test('a returning Google identity keeps its activated state', () async {
    SharedPreferences.setMockInitialValues({
      'local_account': jsonEncode({
        ...accountJson(activated: true),
        'email': 'google@example.com',
      }),
    });
    await LocalAccountStore.mirrorGoogleAccount(
      email: 'google@example.com',
      name: 'Google Viewer',
      avatarUrl: '',
      activated: false,
    );
    final account = await LocalAccountStore.current();
    expect(account!.activated, isTrue);
    expect(await LocalAccountStore.needsActivation(), isFalse);
  });

  test('a pending Google sign-up stays pending on the next attempt', () async {
    SharedPreferences.setMockInitialValues({
      'local_account': jsonEncode({
        ...accountJson(activated: false),
        'email': 'google@example.com',
      }),
    });
    await LocalAccountStore.mirrorGoogleAccount(
      email: 'google@example.com',
      name: 'Google Viewer',
      avatarUrl: '',
      activated: true,
    );
    final account = await LocalAccountStore.current();
    expect(account!.activated, isFalse);
    expect(await LocalAccountStore.needsActivation(), isTrue);
  });

  test('a different Google address replaces the previous profile', () async {
    SharedPreferences.setMockInitialValues({
      'local_account': jsonEncode({
        ...accountJson(activated: true),
        'email': 'old@example.com',
        'name': 'Old Name',
      }),
    });
    await LocalAccountStore.mirrorGoogleAccount(
      email: 'new@example.com',
      name: 'New Name',
      avatarUrl: '',
      activated: true,
    );
    final account = await LocalAccountStore.current();
    expect(account!.email, 'new@example.com');
    expect(account.name, 'New Name');
    expect(account.activated, isTrue);
  });
}
