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
  });

  /// Human-facing version label, e.g. `1.0.2`.
  final String version;

  /// Numeric build number; the app compares against its own bundle build.
  final int build;

  /// Optional release notes shown in the update dialog.
  final String? notes;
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
      );
    } catch (_) {
      return null;
    }
  }

  /// Automatic check for app launch / resume.
  ///
  /// Returns the manifest only when a newer build exists AND this build has
  /// not been shown before; null in every other case (throttled, up to date,
  /// unreachable, or already notified). The caller shows the dialog and then
  /// records the notification with [markNotified].
  Future<AppUpdateInfo?> autoCheck() async {
    final prefs = await SharedPreferences.getInstance();
    final last = prefs.getInt(_kLastCheck) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - last < autoCheckInterval.inMilliseconds) return null;
    await prefs.setInt(_kLastCheck, now);

    final manifest = await fetchManifest();
    if (manifest == null) return null;
    if (manifest.build <= await currentBuild()) return null;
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
    return manifest;
  }

  /// Remembers that [update] was already shown to the user, so the automatic
  /// check stays silent for this build from now on.
  Future<void> markNotified(AppUpdateInfo update) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kLastNotifiedBuild, update.build);
  }
}
