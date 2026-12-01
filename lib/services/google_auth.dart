import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show PlatformException;
import 'package:google_sign_in/google_sign_in.dart';

import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/local_account_store.dart';

/// Outcome of a Google sign-in attempt.
enum GoogleAuthStatus { success, cancelled, failed }

class GoogleAuthResult {
  const GoogleAuthResult(this.status, {this.message, this.email});

  final GoogleAuthStatus status;
  final String? message;
  final String? email;

  bool get isSuccess => status == GoogleAuthStatus.success;
}

/// Google sign-in through Firebase Auth.
///
/// Coexists with the manual on-device account: this is the cloud path, where the
/// Firebase user is the identity and the lists are mirrored to Firestore. The
/// display name and avatar Google returns are cached in [LocalAccountStore] so
/// the header, lists and guards keep one profile source either way.
class GoogleAuth {
  GoogleAuth._();

  static final GoogleAuth instance = GoogleAuth._();

  /// Google needs the iOS client id; the app ships the matching reversed client
  /// id as a URL scheme in Info.plist, which is how the native SDK returns to the
  /// app after the consent screen.
  static const String iosClientId =
      '910223855292-ubp8d963m94dvmbeau7og9c05b597n3a.apps.googleusercontent.com';

  /// Codes google_sign_in reports when the user simply closed the sheet.
  static const Set<String> _cancelCodes = {
    'sign_in_canceled',
    'sign_in_required',
  };

  GoogleSignIn get _google => GoogleSignIn(
    clientId: iosClientId,
    scopes: const ['email', 'profile'],
  );

  /// The signed-in Firebase user, or null.
  User? get currentUser {
    try {
      return FirebaseAuth.instance.currentUser;
    } catch (_) {
      // Firebase not initialised on this platform.
      return null;
    }
  }

  /// True when Firebase is usable here and a user is signed in.
  Future<bool> canEnter() async {
    if (!await CloudAccount.instance.init()) return false;
    return currentUser != null;
  }

  /// Runs the Google consent flow and signs into Firebase with the result.
  Future<GoogleAuthResult> signIn() async {
    if (!await CloudAccount.instance.init()) {
      return const GoogleAuthResult(
        GoogleAuthStatus.failed,
        message: 'تعذّر الاتصال بخدمة الحسابات، تحقّق من اتصالك ثم أعد المحاولة',
      );
    }

    try {
      final account = await _google.signIn();
      if (account == null) {
        return const GoogleAuthResult(GoogleAuthStatus.cancelled);
      }

      final auth = await account.authentication;
      final credential = GoogleAuthProvider.credential(
        idToken: auth.idToken,
        accessToken: auth.accessToken,
      );
      final userCredential = await FirebaseAuth.instance.signInWithCredential(
        credential,
      );
      final user = userCredential.user;
      if (user == null) {
        return const GoogleAuthResult(
          GoogleAuthStatus.failed,
          message: 'تعذّر إنشاء الجلسة، حاول مرة أخرى',
        );
      }

      final bindingError = await LocalAccountStore.mirrorGoogleAccount(
        email: user.email ?? account.email,
        name: (user.displayName ?? account.displayName ?? '').trim(),
        avatarUrl: user.photoURL ?? account.photoUrl ?? '',
      );
      if (bindingError != null) {
        // Another account already owns this device: drop the Firebase session so
        // the mismatch cannot persist, and report it.
        await FirebaseAuth.instance.signOut();
        await _google.signOut();
        return GoogleAuthResult(
          GoogleAuthStatus.failed,
          message: bindingError,
        );
      }
      // Deliberately NO hydrateLocal() here: signing in with Google must not
      // pull the cloud lists over this device's data. Local stays authoritative;
      // the cloud is only written to.

      debugPrint('[GoogleAuth] signed in as ${user.email}');
      return GoogleAuthResult(GoogleAuthStatus.success, email: user.email);
    } on PlatformException catch (e) {
      debugPrint('[GoogleAuth] platform exception: ${e.code} ${e.message}');
      if (_cancelCodes.contains(e.code)) {
        return const GoogleAuthResult(GoogleAuthStatus.cancelled);
      }
      return const GoogleAuthResult(
        GoogleAuthStatus.failed,
        message: 'تعذّر إكمال تسجيل الدخول، حاول مرة أخرى',
      );
    } catch (e) {
      debugPrint('[GoogleAuth] sign-in failed: $e');
      return const GoogleAuthResult(
        GoogleAuthStatus.failed,
        message: 'تعذّر الاتصال بخدمة الحسابات',
      );
    }
  }

  /// Signs out of both Google and Firebase; local content stays on the device.
  Future<void> signOut() async {
    try {
      await _google.signOut();
    } catch (e) {
      debugPrint('[GoogleAuth] google sign-out failed: $e');
    }
    await CloudAccount.instance.signOut();
  }
}
