import 'package:video_player/video_player.dart';
import 'package:flutter/foundation.dart';

class VideoPlayerPool {
  static final Map<String, VideoPlayerController> _controllers = {};
  static final Map<String, bool> _isInitialized = {};
  static final Map<String, Future<void>> _initFutures = {};
  static final Map<String, int> _refCounts = {};
  static const Duration _orphanEvictionDelay = Duration(seconds: 40);

  /// Starts initializing a controller if it doesn't exist, but does not acquire it.
  /// Used for aggressive pre-fetching in the background without locking it.
  static void prepare(String url) {
    _createIfNotExists(url);
    // Keep pre-warmed controllers alive a little longer so detail-page
    // prefetching still helps when the user pauses briefly before pressing play.
    Future.delayed(_orphanEvictionDelay, () {
      if (_refCounts[url] == 0 && _controllers.containsKey(url)) {
        debugPrint(
          '[VideoPlayerPool] Evicting orphaned pre-warmed controller: $url',
        );
        _controllers[url]?.dispose();
        _controllers.remove(url);
        _isInitialized.remove(url);
        _initFutures.remove(url);
        _refCounts.remove(url);
      }
    });
  }

  /// Acquires a controller, incrementing its reference count.
  /// Must be paired with a corresponding [release] call.
  static VideoPlayerController acquire(String url) {
    final controller = _createIfNotExists(url);
    _refCounts[url] = (_refCounts[url] ?? 0) + 1;
    debugPrint('[VideoPlayerPool] Acquired $url. RefCount: ${_refCounts[url]}');
    return controller;
  }

  /// Releases a controller, decrementing its reference count.
  /// If the count reaches 0, the controller is disposed and removed from the pool.
  static void release(String url) {
    if (!_refCounts.containsKey(url)) {
      // If it was only prepared but never acquired, it's safe to dispose.
      if (_controllers.containsKey(url)) {
        debugPrint('[VideoPlayerPool] Disposing unacquired controller: $url');
        _controllers[url]?.dispose();
        _controllers.remove(url);
        _isInitialized.remove(url);
        _initFutures.remove(url);
      }
      return;
    }

    _refCounts[url] = _refCounts[url]! - 1;
    debugPrint('[VideoPlayerPool] Released $url. RefCount: ${_refCounts[url]}');

    if (_refCounts[url]! <= 0) {
      debugPrint('[VideoPlayerPool] Disposing controller (RefCount 0): $url');
      _controllers[url]?.dispose();
      _controllers.remove(url);
      _isInitialized.remove(url);
      _initFutures.remove(url);
      _refCounts.remove(url);
    }
  }

  static VideoPlayerController _createIfNotExists(String url) {
    if (_controllers.containsKey(url)) {
      return _controllers[url]!;
    }

    debugPrint(
      '[VideoPlayerPool] Background initializing new controller for: $url',
    );
    final controller = VideoPlayerController.networkUrl(
      Uri.parse(url),
      formatHint: url.contains('m3u8') ? VideoFormat.hls : null,
    );

    _controllers[url] = controller;
    _isInitialized[url] = false;
    _refCounts[url] = 0; // Starting with 0 refs (pre-warmed)

    final initFuture = controller.initialize();
    _initFutures[url] = initFuture;

    initFuture
        .then((_) {
          _isInitialized[url] = true;
          debugPrint('[VideoPlayerPool] Background Init Success: $url');
        })
        .catchError((e) {
          debugPrint('[VideoPlayerPool] Background Init Error: $e');
          _controllers[url]?.dispose();
          _controllers.remove(url);
          _initFutures.remove(url);
          _refCounts.remove(url);
          _isInitialized.remove(url);
        });

    return controller;
  }

  static bool isReady(String url) => _isInitialized[url] == true;
  static Future<void>? getInitFuture(String url) => _initFutures[url];
}
