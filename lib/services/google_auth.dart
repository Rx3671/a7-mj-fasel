import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show PlatformException;
import 'package:google_sign_in/google_sign_in.dart';

import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/local_account_store.dart';
import 'package:fasel_plus/services/subscription_access.dart';

/// Outcome of a Google sign-in attempt.
enum GoogleAuthStatus { success, cancelled, failed }

/// Profile the caller collected for a brand-new Google account.
typedef GoogleProfileChoice = ({String name, String avatarUrl});

/// Asks the viewer for the profile name and avatar that a manual sign-up also
/// requires. Returning null cancels the sign-in.
typedef GoogleProfileChooser =
    Future<GoogleProfileChoice?> Function({
      required String email,
      required String suggestedName,
      required String googleName,
      required String googleAvatar,
    });

class GoogleAuthResult {
  const GoogleAuthResult(this.status, {this.message, this.email});

  final GoogleAuthStatus status;
  final String? message;
  final String? email;

  bool get isSuccess => status == GoogleAuthStatus.success;
}

/// What a completed Google consent means for this device.
enum GoogleAccountFlow {
  /// A known account (locally or in the cloud): open the app; playback still
  /// needs an active subscription.
  existingSignIn,

  /// A Google sign-up that stopped before redeeming a code: finish activation.
  finishSignUp,

  /// First time this identity is seen: profile step, then the code.
  newSignUp,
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

  GoogleSignIn get _google =>
      GoogleSignIn(clientId: iosClientId, scopes: const ['email', 'profile']);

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

  /// Pure decision used by [signIn]; exposed so the rule is testable without
  /// Firebase or a Google consent sheet.
  static GoogleAccountFlow flowFor({
    required bool localMatches,
    required bool localActivated,
    required bool cloudAccountExists,
  }) {
    if (localMatches) {
      return localActivated
          ? GoogleAccountFlow.existingSignIn
          : GoogleAccountFlow.finishSignUp;
    }
    return cloudAccountExists
        ? GoogleAccountFlow.existingSignIn
        : GoogleAccountFlow.newSignUp;
  }

  /// Runs the Google consent flow and signs into Firebase with the result.
  ///
  /// A Google identity that is not on this device yet goes through the same two
  /// requirements as a manual sign-up: the viewer picks a profile name and
  /// avatar ([chooseProfile]) and the account is stored as pending activation,
  /// so the app asks for a subscription code before it opens. A returning
  /// Google account keeps its stored profile and activation state.
  Future<GoogleAuthResult> signIn({GoogleProfileChooser? chooseProfile}) async {
    if (!await CloudAccount.instance.init()) {
      return const GoogleAuthResult(
        GoogleAuthStatus.failed,
        message:
            'تعذّر الاتصال بخدمة الحسابات، تحقّق من اتصالك ثم أعد المحاولة',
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

      final email = (user.email ?? account.email).trim().toLowerCase();
      final googleName = (user.displayName ?? account.displayName ?? '').trim();
      final googleAvatar = user.photoURL ?? account.photoUrl ?? '';
      final existing = await LocalAccountStore.current();
      final localMatches =
          email.isNotEmpty &&
          existing != null &&
          existing.email.trim().toLowerCase() == email;
      // A Google identity with no profile document is new to the product: it
      // signs up (profile step + code). One with a document is signing in on
      // this device: it may browse, and only playback asks for a code.
      final cloudAccountExists = localMatches
          ? true
          : await CloudAccount.instance.hasExistingAccount();
      final flow = flowFor(
        localMatches: localMatches,
        localActivated: existing?.activated ?? true,
        cloudAccountExists: cloudAccountExists,
      );

      late final String name;
      late final String avatarUrl;
      var activated = true;
      if (flow == GoogleAccountFlow.newSignUp) {
        GoogleProfileChoice? choice;
        if (chooseProfile != null) {
          choice = await chooseProfile(
            email: email,
            suggestedName: LocalAccountStore.suggestedName(email),
            googleName: googleName,
            googleAvatar: googleAvatar,
          );
          if (choice == null) {
            // The profile step is required for a new Google identity; walking
            // away must not leave a half-bound local account behind.
            await FirebaseAuth.instance.signOut();
            await _google.signOut();
            return const GoogleAuthResult(GoogleAuthStatus.cancelled);
          }
        }
        name =
            choice?.name ??
            (googleName.isEmpty
                ? LocalAccountStore.suggestedName(email)
                : googleName);
        avatarUrl = choice?.avatarUrl ?? googleAvatar;
        // A brand-new Google identity is a sign-up: the code is required before
        // the app opens.
        activated = !SubscriptionAccess.configured;
      } else if (flow == GoogleAccountFlow.finishSignUp) {
        // A Google sign-up that stopped at the code step earlier: keep its
        // profile and its pending state, so activation is still required.
        name = existing!.name;
        avatarUrl = existing.avatarUrl;
        activated = existing.activated;
      } else {
        // Known account signing in: the local record (when there is one) wins
        // inside [LocalAccountStore.mirrorGoogleAccount]; otherwise the cloud
        // profile does. The app opens for browsing; playback still asks the
        // subscription server.
        name = existing?.name ?? googleName;
        avatarUrl = existing?.avatarUrl ?? googleAvatar;
      }

      final bindingError = await LocalAccountStore.mirrorGoogleAccount(
        email: email,
        name: name,
        avatarUrl: avatarUrl,
        activated: activated,
      );
      if (bindingError != null) {
        // Another account already owns this device: drop the Firebase session so
        // the mismatch cannot persist, and report it.
        await FirebaseAuth.instance.signOut();
        await _google.signOut();
        return GoogleAuthResult(GoogleAuthStatus.failed, message: bindingError);
      }
      // Pulls the whole account back from Firebase (watchlist, continue
      // watching, finished), not just playback time.
      unawaited(CloudAccount.instance.hydrateLocal());

      debugPrint('[GoogleAuth] $flow for $email');
      return GoogleAuthResult(GoogleAuthStatus.success, email: email);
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
