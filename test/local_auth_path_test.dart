import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/core/config/fixed_account.dart';
import 'package:fasel_plus/services/local_account_store.dart';
import 'package:fasel_plus/services/local_auth_path.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalAccountStore.remove();
  });

  group('account file', () {
    test('holds the transport account only', () {
      expect(FixedAccount.email, 'abdulmajeed-35@hotmail.com');
      expect(FixedAccount.password, isNotEmpty);
      expect(FixedAccount.profileName, 'Badr');
    });
  });

  group('suggested profile name', () {
    test('derives a name from the e-mail local part', () {
      expect(LocalAccountStore.suggestedName('badr@x.com'), 'badr');
      expect(LocalAccountStore.suggestedName('abdul.majeed@x.com'), 'abdul majeed');
      expect(LocalAccountStore.suggestedName('a_b-c@x.com'), 'a b c');
    });
  });

  group('local registration', () {
    test('rejects a bad e-mail, short password and short name', () async {
      expect(await LocalAccSignUp(email: 'nope'), isNotNull);
      expect(await LocalAccSignUp(email: 'a@b.com', password: '123', name: 'ok'), isNotNull);
      expect(await LocalAccSignUp(email: 'a@b.com', password: 'secret12', name: 'x'), isNotNull);
    });

    test('creates the account and opens the session', () async {
      expect(await LocalAccSignUp(email: 'a@b.com', password: 'secret12', name: 'Badr'), isNull);
      final acc = await LocalAccountStore.current();
      expect(acc?.email, 'a@b.com');
      expect(acc?.name, 'Badr');
      expect(await LocalAuthPath.canEnter(), isTrue);
    });

    test('keeps the typed profile name separate from the e-mail', () async {
      await LocalAccSignUp(email: 'someone@x.com', password: 'secret12', name: 'بروفايلي');
      final acc = await LocalAccountStore.current();
      expect(acc?.name, 'بروفايلي');
      expect(acc?.name, isNot(acc?.email));
    });
  });

  group('local sign in', () {
    test('gates the app before any account exists', () async {
      expect(await LocalAuthPath.canEnter(), isFalse);
      expect(
        await LocalAuthPath.signIn(email: 'a@b.com', password: 'secret12'),
        isNotNull,
      );
    });

    test('accepts the right password and rejects a wrong one', () async {
      await LocalAccSignUp(email: 'a@b.com', password: 'secret12', name: 'Badr');
      await LocalAuthPath.signOut();
      expect(await LocalAuthPath.canEnter(), isFalse);

      expect(
        await LocalAuthPath.signIn(email: 'a@b.com', password: 'wrong'),
        isNotNull,
      );
      expect(
        await LocalAuthPath.signIn(email: 'a@b.com', password: 'secret12'),
        isNull,
      );
      expect(await LocalAuthPath.canEnter(), isTrue);
    });

    test('e-mail matching ignores case', () async {
      await LocalAccSignUp(email: 'A@B.com', password: 'secret12', name: 'Badr');
      await LocalAuthPath.signOut();
      expect(
        await LocalAuthPath.signIn(email: 'a@b.COM', password: 'secret12'),
        isNull,
      );
    });

    test('sign-out keeps the account for the next sign-in', () async {
      await LocalAccSignUp(email: 'a@b.com', password: 'secret12', name: 'Badr');
      await LocalAuthPath.signOut();
      expect(await LocalAccountStore.current(), isNotNull);
      expect(await LocalAuthPath.canEnter(), isFalse);
    });
  });
}

Future<String?> LocalAccSignUp({
  required String email,
  String password = 'secret12',
  String name = 'Badr',
}) => LocalAuthPath.signUp(email: email, password: password, name: name);
