import 'package:flutter_test/flutter_test.dart';

import 'package:fasel_plus/services/google_auth.dart';

/// The Google rule: a brand-new identity signs up (profile + code), a known
/// account signs in and may browse; only playback asks for a code.
void main() {
  test('a first-time Google identity must sign up', () {
    expect(
      GoogleAuth.flowFor(
        localMatches: false,
        localActivated: true,
        cloudAccountExists: false,
      ),
      GoogleAccountFlow.newSignUp,
    );
  });

  test('a Google account that already exists in the cloud just signs in', () {
    expect(
      GoogleAuth.flowFor(
        localMatches: false,
        localActivated: true,
        cloudAccountExists: true,
      ),
      GoogleAccountFlow.existingSignIn,
    );
  });

  test('a known local Google account signs in', () {
    expect(
      GoogleAuth.flowFor(
        localMatches: true,
        localActivated: true,
        cloudAccountExists: true,
      ),
      GoogleAccountFlow.existingSignIn,
    );
  });

  test('a Google sign-up left before the code finishes activation', () {
    expect(
      GoogleAuth.flowFor(
        localMatches: true,
        localActivated: false,
        cloudAccountExists: true,
      ),
      GoogleAccountFlow.finishSignUp,
    );
  });
}
