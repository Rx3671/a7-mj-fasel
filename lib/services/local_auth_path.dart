import 'package:flutter/foundation.dart' show debugPrint;

import 'package:fasel_plus/services/google_auth.dart';
import 'package:fasel_plus/services/local_account_store.dart';

/// The session layer that gates the app.
///
/// Two ways in, one gate:
/// * **manual** — the on-device account ([LocalAccountStore]) the app has always
///   had: e-mail + password typed by the user, nothing leaves the phone.
/// * **Google** — Firebase Auth, which also mirrors the lists to Firestore.
///
/// Both end with a record in [LocalAccountStore], so the header and the lists
/// keep a single profile source regardless of which path was used.
class LocalAuthPath {
  const LocalAuthPath._();

  static const String _tag = 'AuthGate';

  /// True when the app may open straight into the content.
  ///
  /// Either a Firebase user is signed in, or a local account exists with an open
  /// session.
  static Future<bool> canEnter() async {
    if (await LocalAccountStore.isSignedIn()) {
      debugPrint('[$_tag] canEnter=true (local)');
      return true;
    }
    final cloud = await GoogleAuth.instance.canEnter();
    debugPrint('[$_tag] canEnter=$cloud (google)');
    return cloud;
  }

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

  /// Google sign-in through Firebase Auth. Returns an error message or null.
  static Future<String?> signInWithGoogle() async {
    final result = await GoogleAuth.instance.signIn();
    if (result.isSuccess) return null;
    if (result.status == GoogleAuthStatus.cancelled) {
      return 'أُلغيت عملية الدخول';
    }
    return result.message ?? 'تعذّر تسجيل الدخول عبر Google';
  }

  /// Closes the local session; the account stays for the next sign-in.
  static Future<void> signOut() => LocalAccountStore.signOut();
}
