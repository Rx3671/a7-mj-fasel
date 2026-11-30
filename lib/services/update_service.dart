import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/cloud_account.dart';

/// A version manifest entry published from the admin web page (Firestore).
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.build,
    this.notes,
    this.forced = false,
  });

  /// Human-facing version label, e.g. `1.0.2`.
  final String version;

  /// Numeric build number; the app compares against its own bundle build.
  final int build;

  /// Optional release notes shown in the update dialog.
  final String? notes;

  /// A forced update cannot be skipped: the message blocks the screen, cannot
  /// be dismissed by tapping outside or back, and is re-shown on every
  /// launch/resume until the build catches up or the admin turns it off.
  final bool forced;

  Map<String, dynamic> toJson() => {
    'version': version,
    'build': build,
    'notes': notes,
    'forced': forced,
  };

  static AppUpdateInfo? fromJson(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final build = (raw['build'] as num?)?.toInt();
    final version = raw['version']?.toString() ?? '';
    if (build == null || build <= 0 || version.isEmpty) return null;
    return AppUpdateInfo(
      version: version,
      build: build,
      notes: raw['notes']?.toString(),
      forced: raw['forced'] == true,
    );
  }
}

/// In-app update check against the message published from the admin web page.
///
/// The message lives in Firestore (`app/update`), written by the admin page, so
/// it can be changed without redeploying. The local version is read from the
/// bundle itself (`package_info_plus`), so the comparison is build-number based
/// and cannot drift from pubspec.
///
/// Auto checks (app launch / resume) are throttled to one request per
/// [autoCheckInterval] and alert at most once per published build, so a
/// dismissed dialog does not nag on every reopen. Manual checks from the
/// settings page are never throttled and always report their result.
class UpdateService {
  UpdateService._();

  static final UpdateService instance = UpdateService._();

  /// Minimum gap between automatic checks.
  static const Duration autoCheckInterval = Duration(hours: 6);

  static const String _kLastCheck = 'update_last_check_at';
  static const String _kLastNotifiedBuild = 'update_last_notified_build';
  static const String _kForcedManifest = 'update_forced_manifest';

  int? _currentBuild;

  /// Build number of the running bundle.
  Future<int> currentBuild() async {
    if (_currentBuild != null) return _currentBuild!;
    try {
      final info = await PackageInfo.fromPlatform();
      _currentBuild = int.tryParse(info.buildNumber) ?? 0;
    } catch (_) {
      _currentBuild = 0;
    }
    return _currentBuild!;
  }

  /// Version label of the running bundle, e.g. `1.0.0`.
  Future<String> currentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return info.version;
    } catch (_) {
      return '';
    }
  }

  /// Reads the update message from Firestore (`app/update`).
  ///
  /// Returns null when Firebase is unavailable, the document is missing or
  /// disabled, or it carries no usable build number — never throws.
  Future<AppUpdateInfo?> fetchManifest() async {
    try {
      await CloudAccount.instance.init();
      if (!CloudAccount.instance.enabled) return null;
      final snap = await FirebaseFirestore.instance
          .collection('app')
          .doc('update')
          .get();
      if (!snap.exists) return null;
      final data = snap.data();
      if (data == null) return null;
      // The admin can turn the message off without deleting it.
      if ((data['enabled'] as bool?) == false) return null;

      final build = (data['build'] as num?)?.toInt();
      final version = data['version']?.toString() ?? '';
      if (build == null || build <= 0 || version.isEmpty) return null;
      return AppUpdateInfo(
        version: version,
        build: build,
        notes: data['notes']?.toString(),
        forced: data['forced'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  /// Automatic check for app launch / resume.
  ///
  /// Returns the manifest only when a newer build exists AND (for optional
  /// updates) this build has not been shown before. A forced update is
  /// returned on every call: its manifest is cached locally while active, so
  /// the re-show costs no extra read. Null in every other case.
  Future<AppUpdateInfo?> autoCheck() async {
    final prefs = await SharedPreferences.getInstance();

    // A forced update stays active across launches without re-reading: the
    // admin page can leave it on for days and it still greets every open.
    final rawForced = prefs.getString(_kForcedManifest);
    if (rawForced != null) {
      final forcedManifest = _decodeManifest(rawForced);
      if (forcedManifest != null &&
          forcedManifest.build > await currentBuild()) {
        return forcedManifest;
      }
      // The app caught up while the cached manifest lingered: drop it.
      await prefs.remove(_kForcedManifest);
    }

    final last = prefs.getInt(_kLastCheck) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - last < autoCheckInterval.inMilliseconds) return null;
    await prefs.setInt(_kLastCheck, now);

    final manifest = await fetchManifest();
    if (manifest == null) return null;
    if (manifest.build <= await currentBuild()) return null;
    if (manifest.forced) {
      await prefs.setString(_kForcedManifest, jsonEncode(manifest.toJson()));
      return manifest;
    }
    if (prefs.getInt(_kLastNotifiedBuild) == manifest.build) return null;
    return manifest;
  }

  /// Manual check from the settings page. Never throttled: always performs
  /// the read and returns the published manifest (which may be the same
  /// version the app already runs).
  Future<AppUpdateInfo?> checkNow() async {
    final manifest = await fetchManifest();
    if (manifest == null) return null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kLastCheck, DateTime.now().millisecondsSinceEpoch);
    if (manifest.forced && manifest.build > await currentBuild()) {
      await prefs.setString(_kForcedManifest, jsonEncode(manifest.toJson()));
    }
    return manifest;
  }

  AppUpdateInfo? _decodeManifest(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return AppUpdateInfo.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  /// Remembers that [update] was already shown to the user, so the automatic
  /// check stays silent for this build from now on.
  Future<void> markNotified(AppUpdateInfo update) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kLastNotifiedBuild, update.build);
  }
}
