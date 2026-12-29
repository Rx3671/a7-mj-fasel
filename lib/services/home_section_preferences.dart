import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persists which sections should be visible on the home screen.
///
/// Settings and the home tab share one notifier so toggles take effect without
/// restarting the application or leaving the settings screen.
class HomeSectionPreferences extends ChangeNotifier {
  HomeSectionPreferences({
    Future<SharedPreferences> Function()? preferencesProvider,
  }) : _preferencesProvider =
           preferencesProvider ?? SharedPreferences.getInstance;

  static final HomeSectionPreferences instance = HomeSectionPreferences();

  static const String _storageKey = 'hidden_home_sections_v1';

  static const String continueWatchingSectionId = 'home:continue_watching';

  final Future<SharedPreferences> Function() _preferencesProvider;
  Set<String> _hiddenIds = <String>{};
  bool _isLoaded = false;
  Future<void>? _loadFuture;
  Future<void> _writeQueue = Future<void>.value();

  bool get isLoaded => _isLoaded;
  Set<String> get hiddenIds => Set.unmodifiable(_hiddenIds);

  bool isHidden(String id) => _hiddenIds.contains(id);

  static String shoofliveCategoryId(String slug) => 'shooflive:$slug';

  static bool isContinueWatchingSection({
    required String title,
    required String requestKey,
  }) =>
      title.contains('متابعة المشاهدة') ||
      title.contains('أكمل المشاهدة') ||
      title.contains('اكمل المشاهدة') ||
      requestKey.contains('continue') ||
      requestKey.contains('watching');

  static String sliderSectionId({
    required String title,
    required String requestKey,
  }) {
    if (isContinueWatchingSection(title: title, requestKey: requestKey)) {
      return continueWatchingSectionId;
    }
    final key = requestKey.trim();
    return 'slider:${key.isEmpty ? title.trim() : key}';
  }

  Future<void> load() {
    if (_isLoaded) return Future<void>.value();
    return _loadFuture ??= _load();
  }

  Future<void> _load() async {
    try {
      final preferences = await _preferencesProvider();
      _hiddenIds =
          preferences.getStringList(_storageKey)?.toSet() ?? <String>{};
      // These controls were available in an older settings version but are now
      // fixed as visible, so discard their stale hidden preferences.
      _hiddenIds.removeAll({'home:featured', continueWatchingSectionId});
    } catch (_) {
      // A preference-store failure should not block the home screen; default to
      // showing every section and allow future writes to retry.
      _hiddenIds = <String>{};
    } finally {
      _isLoaded = true;
      _loadFuture = null;
      notifyListeners();
    }
  }

  Future<void> setHidden(String id, bool hidden) async {
    await load();
    final normalizedId = id.trim();
    if (normalizedId.isEmpty || normalizedId == continueWatchingSectionId) {
      return;
    }

    final next = Set<String>.of(_hiddenIds);
    final changed = hidden ? next.add(normalizedId) : next.remove(normalizedId);
    if (!changed) return;

    _hiddenIds = next;
    notifyListeners();
    await _persist();
  }

  Future<void> showAll() async {
    await load();
    if (_hiddenIds.isEmpty) return;
    _hiddenIds = <String>{};
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() {
    final snapshot = _hiddenIds.toList()..sort();
    final write = _writeQueue.catchError((Object _) {}).then((_) async {
      final preferences = await _preferencesProvider();
      await preferences.setStringList(_storageKey, snapshot);
    });
    _writeQueue = write;
    return write;
  }
}
