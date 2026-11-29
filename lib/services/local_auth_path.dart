import 'package:flutter/foundation.dart' show debugPrint;

import 'package:fasel_plus/services/local_account_store.dart';

/// The local session layer that now gates the app.
///
/// Deliberately independent of the silent service account and of anything on
/// faselplus.ac:
///
/// * [canEnter] — an account exists and its session is open.
/// * [signIn] / [signUp] / [signOut] — all handled on the device through
///   [LocalAccountStore].
///
/// The transport account used for content keeps running underneath; this
/// class never reads or writes it.
class LocalAuthPath {
  const LocalAuthPath._();

  static const String _tag = 'LocalAuth';

  /// True when the app may open straight into the content.
  static Future<bool> canEnter() async {
    final ok = await LocalAccountStore.isSignedIn();
    debugPrint('[$_tag] canEnter=$ok');
    return ok;
  }

  /// Validates credentials and opens the session.
  static Future<String?> signIn({
    required String email,
    required String password,
  }) {
    return LocalAccountStore.signIn(email: email, password: password);
  }

  /// Creates the local account and opens the session.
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
