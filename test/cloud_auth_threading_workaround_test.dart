import 'package:fasel_plus/services/cloud_account.dart';
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
// ignore: implementation_imports
import 'package:firebase_auth_platform_interface/src/method_channel/method_channel_firebase_auth.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    FirebaseAuthPlatform.disableAuthEventChannelsOnWindows = false;
  });

  test('enables the auth-channel workaround only for native Windows', () {
    CloudAccount.configureAuthThreadingWorkaround(
      isWeb: false,
      platform: TargetPlatform.windows,
    );
    expect(FirebaseAuthPlatform.disableAuthEventChannelsOnWindows, isTrue);
    expect(
      MethodChannelFirebaseAuth.shouldSkipAuthEventChannels(
        isWeb: false,
        platform: TargetPlatform.windows,
      ),
      isTrue,
    );

    CloudAccount.configureAuthThreadingWorkaround(
      isWeb: true,
      platform: TargetPlatform.windows,
    );
    expect(FirebaseAuthPlatform.disableAuthEventChannelsOnWindows, isFalse);
    expect(
      MethodChannelFirebaseAuth.shouldSkipAuthEventChannels(
        isWeb: true,
        platform: TargetPlatform.windows,
      ),
      isFalse,
    );

    CloudAccount.configureAuthThreadingWorkaround(
      isWeb: false,
      platform: TargetPlatform.android,
    );
    expect(FirebaseAuthPlatform.disableAuthEventChannelsOnWindows, isFalse);
    expect(
      MethodChannelFirebaseAuth.shouldSkipAuthEventChannels(
        isWeb: false,
        platform: TargetPlatform.android,
      ),
      isFalse,
    );
  });
}
