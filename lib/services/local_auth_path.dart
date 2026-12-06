import 'package:fasel_plus/services/local_account_store.dart';

class LocalAuthPath {
  const LocalAuthPath._();

  static Future<bool> canEnter() => LocalAccountStore.isSignedIn();

  /// Manual sign-in against the on-device account.
  static Future<String?> signIn({
    required String email,
    required String password,
  }) {
    return LocalAccountStore.signIn(email: email, password: password);
  }

  /// Creates the on-device account and opens its session.
  static Future<String?> signUp({
    required String email,
    required String password,
    required String name,
    String avatarUrl = '',
  }) {
    return LocalAccountStore.register(
      email: email,
      password: password,
      name: name,
      avatarUrl: avatarUrl,
    );
  }

  /// Closes the local session; the account stays for the next sign-in.
  static Future<void> signOut() => LocalAccountStore.signOut();
}
