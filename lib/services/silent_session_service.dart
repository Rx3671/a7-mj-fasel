import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/core/config/fixed_account.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/auth_service.dart';

/// Invisible bridge between the app and faselplus.ac.
///
/// The user never sees this account. It exists only so content requests run on
/// a real, permitted session:
///
/// * the fixed account is signed in silently,
/// * its cookie session is stored and re-verified on every launch,
/// * it is re-signed-in automatically when the server drops it,
/// * its profile stays fixed so the transport profile never drifts.
///
/// It has no UI and no relation to the local account: [run] is called on every
/// start regardless of who is signed in locally.
class SilentSessionService {
  SilentSessionService._();

  static final SilentSessionService instance = SilentSessionService._();

  final AuthService _auth = AuthService();

  /// Session of the transport account, for callers that need a profile.
  UserProfile? get transportProfile => _auth.currentProfile;

  /// Runs once per process; concurrent callers join the same pass.
  Future<void>? _running;

  /// Outcome of the last completed pass, or null while none finished.
  bool? _bridgeReady;

  /// Whether the transport session is usable.
  bool get isReady => _bridgeReady == true;

  /// Establishes and maintains the transport session.
  ///
  /// Never throws; a failure only means the bridge is not ready yet, so the
  /// caller can show a retry while the local account stays untouched.
  Future<void> run() async {
    final running = _running;
    if (running != null) return running;
    final pass = _pass().whenComplete(() => _running = null);
    _running = pass;
    return pass;
  }

  /// Forces a fresh sign-in (after the session was dropped server-side).
  Future<void> recover() async {
    try {
      await _auth.logout();
    } catch (_) {}
    await run();
  }

  Future<void> _pass() async {
    try {
      final bool valid = await _auth.hasValidSession();
      if (valid) {
        await _applyFixedProfile();
        _bridgeReady = true;
        return;
      }

      debugPrint('[Bridge] no session, signing in silently');
      final bool ok = await _auth.login(
        FixedAccount.email,
        FixedAccount.password,
      );
      if (!ok) {
        debugPrint('[Bridge] silent sign-in failed');
        _bridgeReady = false;
        return;
      }

      await (await SharedPreferences.getInstance()).remove(
        'transport_profile_uuid',
      );
      await _applyFixedProfile();
      _bridgeReady = true;
    } catch (e) {
      debugPrint('[Bridge] error: $e');
      _bridgeReady = false;
    }
  }

  /// Selects the fixed profile for the transport session.
  ///
  /// Best-effort: a challenge or an empty list keeps the current profile cookie
  /// instead of failing the whole bridge.
  Future<void> _applyFixedProfile() async {
    final prefs = await SharedPreferences.getInstance();

    UserProfile? match;
    final all = await _auth.fetchProfiles();

    final wanted = FixedAccount.profileName.trim().toLowerCase();
    for (final p in all) {
      final name = p.name.trim().toLowerCase();
      if (name == wanted || name.startsWith('$wanted ')) {
        match = p;
        break;
      }
    }

    if (match == null) {
      final cachedUuid = prefs.getString('transport_profile_uuid');
      if (cachedUuid != null) {
        for (final p in all) {
          if (p.uuid == cachedUuid) {
            match = p;
            break;
          }
        }
      }
    }

    if (match == null) {
      debugPrint('[Bridge] profile "${FixedAccount.profileName}" not found');
      return;
    }

    final bool ok = await _auth.selectProfile(match.uuid);
    _auth.setCurrentProfile(match);
    await prefs.setString('transport_profile_uuid', match.uuid);
    debugPrint('[Bridge] profile=${match.name} ok=$ok');
  }
}
