import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import 'package:fasel_plus/core/models/watch_progress_snapshot.dart';
import 'package:fasel_plus/services/watchlist_service.dart';

class WatchProgressManager {
  static final WatchProgressManager _instance =
      WatchProgressManager._internal();
  factory WatchProgressManager() => _instance;
  WatchProgressManager._internal();

  static const String _prefsKey = 'fasel_watch_progress_v1';
  WatchlistService? _watchlistService;

  // Debouncing setup
  Timer? _saveTimer;
  bool _isDirty = false;
  Map<String, dynamic> _memoryCache = {};
  bool _initializedCache = false;
  final List<WatchProgressSnapshot> _pendingBeforeInit = [];

  void init(WatchlistService service) {
    _watchlistService = service;
    _loadCacheAndFlush();
  }

  Future<void> _loadCacheAndFlush() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = prefs.getString(_prefsKey);
      if (data != null) {
        _memoryCache = jsonDecode(data);
      }
      _initializedCache = true;
      // Drain any snapshots received before init completed
      for (final s in _pendingBeforeInit) {
        _doSaveLocally(s);
      }
      _pendingBeforeInit.clear();
    } catch (_) {
      _initializedCache = true; // Treat error as initialized to prevent permanent block
    }
    flushPending();
  }

  void saveLocally(WatchProgressSnapshot snapshot) {
    if (!_initializedCache) {
      _pendingBeforeInit.add(snapshot); // Queue for later instead of dropping
      return;
    }
    _doSaveLocally(snapshot);
  }

  void _doSaveLocally(WatchProgressSnapshot snapshot) {
    // Check if we already have a newer snapshot for this key
    if (_memoryCache.containsKey(snapshot.key)) {
      final existing = WatchProgressSnapshot.fromMap(
        _memoryCache[snapshot.key],
      );
      if (existing.updatedAt > snapshot.updatedAt) return;
    }

    _memoryCache[snapshot.key] = snapshot.toMap();
    _isDirty = true;
    _scheduleSaveToDisk();
  }

  void _scheduleSaveToDisk() {
    if (_saveTimer?.isActive ?? false) return;
    _saveTimer = Timer(const Duration(seconds: 10), () async {
      if (!_isDirty) return;
      _isDirty = false;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefsKey, jsonEncode(_memoryCache));
      } catch (e) {
        debugPrint('WatchProgressManager flush disk error: $e');
      }
    });
  }

  Future<bool> sendToServer(WatchProgressSnapshot snapshot) async {
    if (_watchlistService == null) return false;

    try {
      final success = await _watchlistService!.saveWatchProgress(
        action: 'add',
        title: snapshot.titleId,
        type: snapshot.type,
        section: snapshot.section,
        season: snapshot.season,
        episode: snapshot.episode,
        playback: snapshot.playbackId,
        position: snapshot.position,
        percent: snapshot.percent,
      );

      if (success) {
        await _removeFromStorage(snapshot.key);
        return true;
      } else {
        // Even if it failed to send, ensure it's saved locally for next flush
        saveLocally(snapshot);
        return false;
      }
    } catch (e) {
      debugPrint('WatchProgressManager sendToServer error: $e');
      saveLocally(snapshot); // Ensure saved on error
      return false;
    }
  }

  Future<void> _removeFromStorage(String key) async {
    if (!_memoryCache.containsKey(key)) return;
    _memoryCache.remove(key);
    _isDirty = true;
    _scheduleSaveToDisk();
  }

  bool _isFlushing = false;

  Future<void> flushPending() async {
    if (_watchlistService == null || _memoryCache.isEmpty || _isFlushing) return;
    _isFlushing = true;
    
    try {
      final keys = _memoryCache.keys.toList();
      for (final key in keys) {
        if (!_memoryCache.containsKey(key)) continue;
        final value = _memoryCache[key];
        final snapshot = WatchProgressSnapshot.fromMap(value);
        
        if (!snapshot.sent) {
          // Send sequentially to avoid spamming and connection pool exhaustion
          final success = await sendToServer(snapshot);
          if (success) {
            // Small delay between successful sends to let other priority 
            // requests (like video chunks) through.
            await Future.delayed(const Duration(milliseconds: 500));
          } else {
            // If it failed, stop flushing for now to avoid multiple errors
            break;
          }
        }
      }
    } catch (e) {
      debugPrint('WatchProgressManager flushPending error: $e');
    } finally {
      _isFlushing = false;
    }
  }
}
