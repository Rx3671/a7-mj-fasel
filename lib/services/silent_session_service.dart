import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/core/config/fixed_account.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/auth_service.dart';

/// Invisible bridge between the app and faselplus.ac.
///
/// The fixed transport account supplies the FaselPlus session used for content
/// requests. It remains separate from the local account/profile shown in the UI.
class SilentSessionService {
  SilentSessionService._(
    this._auth, {
    Duration retryDelay = _defaultRetryDelay,
    String email = FixedAccount.email,
    String password = FixedAccount.password,
  }) : _retryDelay = retryDelay,
       _email = email,
       _password = password;

  static const Duration _defaultRetryDelay = Duration(milliseconds: 500);
  static const Duration _profilesUnavailableBackoff = Duration(seconds: 10);
  static final SilentSessionService instance = SilentSessionService._(
    AuthService(),
  );

  /// An injectable instance for deterministic bridge tests.
  @visibleForTesting
  factory SilentSessionService.forTesting(
    AuthService auth, {
    Duration retryDelay = Duration.zero,
    String transportEmail = 'transport@example.test',
    String transportPassword = 'test-only-password',
  }) => SilentSessionService._(
    auth,
    retryDelay: retryDelay,
    email: transportEmail,
    password: transportPassword,
  );

  final AuthService _auth;
  final Duration _retryDelay;
  final String _email;
  final String _password;

  /// Session of the transport account, never the local viewer profile.
  UserProfile? get transportProfile => _auth.currentProfile;

  /// Concurrent callers join the same bounded initialization pass.
  Future<bool>? _running;

  bool _bridgeReady = false;
  bool _missingFromNonEmptyList = false;
  DateTime? _retryProfilesAfter;

  /// Whether the transport session and its configured content profile are ready.
  bool get isReady => _bridgeReady;

  /// Establishes the shared content session, retrying transient failures a
  /// bounded number of times. A false result means callers must not start
  /// content requests yet; they can offer an explicit retry.
  Future<bool> run({int maxAttempts = 3}) async {
    if (_bridgeReady) return true;
    final running = _running;
    if (running != null) return running;
    final retryAfter = _retryProfilesAfter;
    if (retryAfter != null) {
      if (DateTime.now().isBefore(retryAfter)) return false;
      _retryProfilesAfter = null;
    }

    final attempts = maxAttempts.clamp(1, 3);
    final pass = _runAttempts(attempts);
    _running = pass;
    try {
      return await pass;
    } finally {
      if (identical(_running, pass)) _running = null;
    }
  }

  /// Forces a fresh sign-in after the transport session was dropped.
  Future<bool> recover() async {
    _bridgeReady = false;
    _retryProfilesAfter = null;
    _auth.setCurrentProfile(null);
    try {
      await _auth.logout();
    } catch (error) {
      debugPrint('[Bridge] transport logout before recovery failed: $error');
    }
    return run();
  }

  Future<bool> _runAttempts(int maxAttempts) async {
    _missingFromNonEmptyList = false;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      var fetchedProfiles = false;
      try {
        if (_email.trim().isEmpty || _password.isEmpty) {
          debugPrint('[Bridge] transport credentials are not configured');
          _bridgeReady = false;
          return false;
        }

        final valid = await _auth.hasValidSession();
        if (!valid) {
          debugPrint('[Bridge] no session, signing in silently');
          final signedIn = await _auth.login(_email, _password);
          if (!signedIn) {
            debugPrint('[Bridge] silent sign-in failed (attempt $attempt)');
            _bridgeReady = false;
          } else {
            await (await SharedPreferences.getInstance()).remove(
              'transport_profile_uuid',
            );
            _bridgeReady = await _applyFixedProfile();
            fetchedProfiles = true;
          }
        } else {
          _bridgeReady = await _applyFixedProfile();
          fetchedProfiles = true;
        }

        if (_bridgeReady) return true;
        if (fetchedProfiles && _auth.lastProfilesFetchHadTransientFailure) {
          // Dio already retried 502/503/504 reads and the fast client fallback
          // also failed. Preserve the current cookies/profile and avoid
          // restarting the same request burst from the outer bridge loop.
          _retryProfilesAfter = DateTime.now().add(_profilesUnavailableBackoff);
          debugPrint(
            '[Bridge] profiles endpoint is temporarily unavailable; backing off.',
          );
          return false;
        }
        // If the authenticated response contained other selectable profiles
        // but not the configured one, repeating the same full-page download
        // cannot create the missing profile. Leave recovery to an explicit
        // retry after the account/profile has been checked.
        if (_missingFromNonEmptyList) return false;
      } catch (error) {
        debugPrint('[Bridge] initialization failed (attempt $attempt): $error');
        _bridgeReady = false;
      }

      if (attempt < maxAttempts && _retryDelay > Duration.zero) {
        await Future<void>.delayed(_retryDelay);
      }
    }
    return false;
  }

  /// Selects the configured transport profile and only reports ready after the
  /// server confirms that selection. A stale cached profile is never accepted.
  Future<bool> _applyFixedProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final all = await _auth.fetchProfiles();
    UserProfile? match;

    final wanted = FixedAccount.profileName.trim().toLowerCase();
    for (final profile in all) {
      final name = profile.name.trim().toLowerCase();
      if (name == wanted || name.startsWith('$wanted ')) {
        match = profile;
        break;
      }
    }

    if (match == null) {
      _missingFromNonEmptyList = _auth.lastProfilesFetchHadSelectableProfiles;
      debugPrint(
        _missingFromNonEmptyList
            ? '[Bridge] configured transport profile is absent from the selectable profile list.'
            : '[Bridge] profile list is unavailable or could not be parsed.',
      );
      return false;
    }

    final selected = await _auth.selectProfile(match.uuid);
    if (!selected) {
      debugPrint('[Bridge] transport profile selection failed');
      return false;
    }

    _auth.setCurrentProfile(match);
    await prefs.setString('transport_profile_uuid', match.uuid);
    debugPrint('[Bridge] transport profile selected');
    return true;
  }
}
