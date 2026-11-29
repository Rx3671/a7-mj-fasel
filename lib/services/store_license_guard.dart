import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// Outcome of the store-app licence check.
enum StoreLicense {
  /// The store app is installed on this device.
  installed,

  /// The platform answered and the store app is **not** installed.
  notInstalled,

  /// This platform cannot answer (desktop, or host code missing). Treated as
  /// allowed: a gate that blocks on "cannot tell" would lock paying customers
  /// out of the app for a reason they cannot fix.
  unverifiable,
}

/// Verifies that the A7 store app is installed before the app is used.
///
/// This app ships on **iOS**, where the only public way to ask "is that app
/// here?" is `canOpenURL` on a scheme the other app registers. `url_launcher`'s
/// `canLaunchUrl` does exactly that, and each probed scheme must also appear in
/// `LSApplicationQueriesSchemes` or iOS answers "no" without ever looking.
///
/// The method channel is kept for a host that gains a native probe later; where
/// it is unimplemented the guard falls through to the scheme probe.
class StoreLicenseGuard {
  StoreLicenseGuard._();

  /// Bundle id of the store app that grants access.
  static const String storeBundleId = 'com.a77.ahmed.a7';

  /// Where the "المتجر" button sends someone who is not subscribed.
  static const String storeUrl = 'https://www.a7pluses.com/';

  /// Preference that forces the lock screen, for previewing it without a device.
  static const String forceLockKey = 'store_lock_force';

  /// Preference that skips the check entirely, as a developer escape hatch.
  static const String bypassKey = 'store_lock_bypass';

  static const String _channelName = 'fasel/store_license';
  static const MethodChannel _channel = MethodChannel(_channelName);

  /// Schemes the store app may register. Probed only when the native channel is
  /// unavailable; iOS also needs each one listed under LSApplicationQueriesSchemes.
  static const List<String> probeSchemes = [
    'a7',
    'a7store',
    'a7plus',
    'com.a77.ahmed.a7',
  ];

  /// Runs the check. Never throws.
  static Future<StoreLicense> check() async {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(bypassKey) ?? false) return StoreLicense.installed;
      if (prefs.getBool(forceLockKey) ?? false) return StoreLicense.notInstalled;
    } catch (_) {
      // No preference store: carry on with the real check.
    }

    // 1. Native probe (Android today; iOS if the host code gains it).
    try {
      final installed = await _channel.invokeMethod<bool>('isInstalled', {
        'package': storeBundleId,
      });
      if (installed != null) {
        return installed
            ? StoreLicense.installed
            : StoreLicense.notInstalled;
      }
    } on MissingPluginException {
      debugPrint('[StoreLicense] no native probe on this platform');
    } catch (e) {
      debugPrint('[StoreLicense] native probe failed: $e');
    }

    // 2. Scheme probe.
    for (final scheme in probeSchemes) {
      try {
        if (await canLaunchUrl(Uri.parse('$scheme://'))) {
          return StoreLicense.installed;
        }
      } catch (_) {
        // Scheme unknown or blocked; try the next.
      }
    }

    // 3. Desktop cannot answer, so do not block.
    if (!Platform.isAndroid && !Platform.isIOS) {
      return StoreLicense.unverifiable;
    }
    return StoreLicense.notInstalled;
  }

  /// Opens the store page.
  static Future<bool> openStore() async {
    final uri = Uri.parse(storeUrl);
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('[StoreLicense] could not open store: $e');
      return false;
    }
  }
}
