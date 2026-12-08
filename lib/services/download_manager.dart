import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:fasel_plus/core/utils/app_paths.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';

enum DownloadState { queued, downloading, completed, failed, cancelled, paused }

class DownloadTask {
  final String id; // usually watchUrl or a unique hash
  final String title;
  final String subtitle;
  final String qualityLabel;
  final String downloadUrl;
  final String posterUrl;
  String savePath;
  DownloadState state;
  double progress;
  String fileSizeText;
  int? completedAt;
  int totalBytes;

  DownloadTask({
    required this.id,
    required this.title,
    this.subtitle = '',
    required this.qualityLabel,
    required this.downloadUrl,
    this.posterUrl = '',
    this.savePath = '',
    this.state = DownloadState.queued,
    this.progress = 0.0,
    this.fileSizeText = '',
    this.completedAt,
    this.totalBytes = 0,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'subtitle': subtitle,
      'qualityLabel': qualityLabel,
      'downloadUrl': downloadUrl,
      'posterUrl': posterUrl,
      'savePath': savePath,
      'state': state.index,
      'progress': progress,
      'fileSizeText': fileSizeText,
      'completedAt': completedAt,
      'totalBytes': totalBytes,
    };
  }

  factory DownloadTask.fromMap(Map<String, dynamic> map) {
    return DownloadTask(
      id: map['id'] ?? '',
      title: map['title'] ?? '',
      subtitle: map['subtitle'] ?? '',
      qualityLabel: map['qualityLabel'] ?? '',
      downloadUrl: map['downloadUrl'] ?? '',
      posterUrl: map['posterUrl'] ?? '',
      savePath: map['savePath'] ?? '',
      state: DownloadState.values[map['state'] ?? 0],
      progress: (map['progress'] ?? 0.0).toDouble(),
      fileSizeText: map['fileSizeText'] ?? '',
      completedAt: map['completedAt'],
      totalBytes: map['totalBytes'] ?? 0,
    );
  }
}

class DownloadManager extends ChangeNotifier {
  static final Map<String, DownloadManager> _instances = {};
  factory DownloadManager() {
    final key = AccountDataScope.key(_prefsKey);
    return _instances.putIfAbsent(key, () => DownloadManager._internal(key));
  }
  DownloadManager._internal(this._storageKey);

  // Background callbacks retain their owner's manager and preference key even
  // when another viewer signs in while a download is finishing.
  final String _storageKey;
  final Set<Future<void>> _runningDownloads = {};
  bool _quiescing = false;

  /// Pause the outgoing viewer's jobs before moving/changing account scopes.
  static Future<void> prepareForAccountChange() async {
    final key = AccountDataScope.key(_prefsKey);
    final manager = _instances[key];
    if (manager == null) return;
    // Keep this blocked instance registered across awaits so concurrent callers
    // cannot create a second downloader for the outgoing account.
    manager._quiescing = true;
    await manager.init();
    for (final id in manager._cancelTokens.keys.toList()) {
      manager.pauseDownload(id);
    }
    await Future.wait(manager._runningDownloads.toList());
    await manager._saveToPrefs();
  }

  /// Called only after an authenticated account namespace has been selected.
  static void resumeCurrentAccount() {
    final key = AccountDataScope.key(_prefsKey);
    if (_instances[key]?._quiescing == true) _instances.remove(key);
  }

  /// Removes the deleted viewer's app index. Exported media files are left in
  /// the user's downloads folder rather than deleting arbitrary persisted paths.
  static Future<void> clearCurrentAccountIndex() async {
    await prepareForAccountChange();
    final key = AccountDataScope.key(_prefsKey);
    _instances[key]?._tasks.clear();
    _instances[key]?._mintPages.clear();
    await (await SharedPreferences.getInstance()).remove(key);
  }

  void _launchDownload(DownloadTask task, String fileName) {
    if (_quiescing) return;
    final pending = _executeDownload(task, fileName);
    _runningDownloads.add(pending);
    unawaited(pending.whenComplete(() => _runningDownloads.remove(pending)));
  }

  final Map<String, DownloadTask> _tasks = {};
  final Map<String, CancelToken> _cancelTokens = {};

  /// Minting page per stream URL: the Referer the CDN expects. Cached because
  /// resuming and retrying the same part would otherwise re-ask for it.
  final Map<String, String> _mintPages = {};

  Future<String?> _mintPage(DownloadTask task) async {
    final cached = _mintPages[task.id];
    if (cached != null) return cached;
    final page = await MirrorStreamService().mintPageFor(task.downloadUrl);
    if (page != null && page.isNotEmpty) _mintPages[task.id] = page;
    return page;
  }

  static const String _prefsKey = 'fasel_downloads_v1';
  bool _initialized = false;
  Future<void>? _initializing;

  Map<String, DownloadTask> get tasks => Map.unmodifiable(_tasks);
  List<DownloadTask> get tasksList {
    final list = _tasks.values.toList();
    list.sort((a, b) => (b.completedAt ?? 0).compareTo(a.completedAt ?? 0));
    return list;
  }

  Future<void> init() {
    if (_initialized) return Future<void>.value();
    return _initializing ??= _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String? data = prefs.getString(_storageKey);
      if (data != null) {
        final List<dynamic> decoded = jsonDecode(data);
        for (var item in decoded) {
          final task = DownloadTask.fromMap(item as Map<String, dynamic>);

          // Convert interrupted downloads to paused
          if (task.state == DownloadState.downloading ||
              task.state == DownloadState.queued) {
            task.state = DownloadState.paused;
          }

          _tasks[task.id] = task;
        }
      }
      _initialized = true;
      notifyListeners();
    } catch (e) {
      debugPrint('DownloadManager init error: $e');
    }
  }

  Future<void> _saveToPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final List<Map<String, dynamic>> data = _tasks.values
          .map((t) => t.toMap())
          .toList();
      await prefs.setString(_storageKey, jsonEncode(data));
    } catch (e) {
      debugPrint('DownloadManager save error: $e');
    }
  }

  DownloadTask? getTaskByUrl(String watchUrl) {
    return _tasks[watchUrl];
  }

  Future<void> startDownload({
    required String id,
    required String title,
    String subtitle = '',
    required String qualityLabel,
    required String downloadUrl,
    String posterUrl = '',
    String fileName = '',
  }) async {
    if (_quiescing) return;
    if (!_initialized) await init();
    if (_quiescing) return;

    if (_tasks.containsKey(id)) {
      final existingState = _tasks[id]!.state;
      if (existingState == DownloadState.downloading ||
          existingState == DownloadState.completed) {
        return; // Already downloading or downloaded
      }
    }

    final task = DownloadTask(
      id: id,
      title: title,
      subtitle: subtitle,
      qualityLabel: qualityLabel,
      // Options scraped from the mirror still carry the plain CDN host; the
      // premium edge answers the same signature, so downloads use it too.
      downloadUrl: MirrorStreamService.premiumUrl(downloadUrl),
      posterUrl: posterUrl,
      state: DownloadState.queued,
    );

    _tasks[id] = task;
    notifyListeners();
    _saveToPrefs();

    _launchDownload(task, fileName);
  }

  Future<void> _executeDownload(DownloadTask task, String fileName) async {
    task.state = DownloadState.downloading;
    notifyListeners();

    final cancelToken = CancelToken();
    _cancelTokens[task.id] = cancelToken;

    try {
      int downloadedBytes = 0;
      if (task.savePath.isNotEmpty) {
        final file = File(task.savePath);
        if (await file.exists()) {
          downloadedBytes = await file.length();
        }
      } else {
        // Downloads folder, then Documents: `getApplicationDocumentsDirectory`
        // alone throws `errno 5` on a locked profile. No temp fallback — a file
        // the user cannot find is worse than a clear failure.
        final dir = await AppPaths.downloads();
        if (dir == null) {
          throw StateError('No writable downloads folder available');
        }
        final sanitizedFileName = fileName.replaceAll(
          RegExp(r'[\\/:*?"<>|]'),
          '_',
        );
        final safeName = sanitizedFileName.isNotEmpty
            ? sanitizedFileName
            : "video_${DateTime.now().millisecondsSinceEpoch}.mp4";
        final ownerDirectory = Directory('${dir.path}/$_storageKey');
        await ownerDirectory.create(recursive: true);
        task.savePath = '${ownerDirectory.path}/$safeName';
      }

      final isResuming = downloadedBytes > 0;

      final uri = Uri.tryParse(task.downloadUrl);
      // A stream URL is authorised by the client that minted it (IP-bound), so
      // it is fetched with the playback identity: same User-Agent, same
      // session, and the minting page as Referer.
      final referer = uri == null ? null : await _mintPage(task);
      final streamHeaders = uri == null
          ? const <String, String>{}
          : await MirrorStreamService().streamRequestHeaders(
              uri,
              referer: referer,
            );

      final response = await BaseService().dio.get<ResponseBody>(
        task.downloadUrl,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: true,
          headers: {
            ...streamHeaders,
            if (isResuming) 'Range': 'bytes=$downloadedBytes-',
          },
        ),
        cancelToken: cancelToken,
      );

      final isPartial = response.statusCode == 206;
      if (isResuming && !isPartial) {
        downloadedBytes = 0; // Server ignored range request
      }

      final file = File(task.savePath);
      final raf = file.openSync(
        mode: (isResuming && isPartial) ? FileMode.append : FileMode.write,
      );

      int received = downloadedBytes;
      int total = downloadedBytes;
      final contentLengthHeader = response.headers.value(
        HttpHeaders.contentLengthHeader,
      );
      if (contentLengthHeader != null) {
        final parsedLength = int.tryParse(contentLengthHeader) ?? 0;
        if (isPartial) {
          total += parsedLength;
        } else {
          total = parsedLength;
        }
      }

      try {
        await for (var chunk in response.data!.stream) {
          if (cancelToken.isCancelled) {
            throw cancelToken.cancelError ??
                DioException.requestCancelled(
                  requestOptions: response.requestOptions,
                  reason: "Cancelled by user",
                );
          }
          raf.writeFromSync(chunk);
          received += chunk.length;

          if (total > 0 && total >= received) {
            task.progress = received / total;
            if (task.fileSizeText.isEmpty || task.fileSizeText == 'MB') {
              final sizeMb = total / (1024 * 1024);
              if (sizeMb > 1000) {
                task.fileSizeText = '${(sizeMb / 1024).toStringAsFixed(2)} GB';
              } else {
                task.fileSizeText = '${sizeMb.toStringAsFixed(1)} MB';
              }
            }
            if (received % (1024 * 256) < 65536) {
              notifyListeners();
              _saveToPrefs();
            }
          }
        }
      } finally {
        raf.closeSync();
      }

      task.state = DownloadState.completed;
      task.progress = 1.0;
      task.completedAt = DateTime.now().millisecondsSinceEpoch;
      task.totalBytes = total;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        if (task.state != DownloadState.paused &&
            task.state != DownloadState.cancelled) {
          task.state = DownloadState.cancelled;
        }
      } else {
        task.state = DownloadState.failed;
        debugPrint('Download error: $e');
      }
    } catch (e) {
      task.state = DownloadState.failed;
      debugPrint('Download catch error: $e');
    } finally {
      _cancelTokens.remove(task.id);
      notifyListeners();
      _saveToPrefs();
    }
  }

  void cancelDownload(String id) {
    if (_cancelTokens.containsKey(id)) {
      _cancelTokens[id]!.cancel('Cancelled by user');
      _cancelTokens.remove(id);
    }
    if (_tasks.containsKey(id)) {
      _tasks[id]!.state = DownloadState.cancelled;
      notifyListeners();
      _saveToPrefs();
    }
  }

  void pauseDownload(String id) {
    if (_cancelTokens.containsKey(id)) {
      _cancelTokens[id]!.cancel('Paused by user');
      _cancelTokens.remove(id);
    }
    if (_tasks.containsKey(id)) {
      _tasks[id]!.state = DownloadState.paused;
      notifyListeners();
      _saveToPrefs();
    }
  }

  void resumeDownload(String id) {
    if (_tasks.containsKey(id)) {
      final task = _tasks[id]!;
      if (task.state == DownloadState.paused ||
          task.state == DownloadState.failed) {
        _launchDownload(task, '');
      }
    }
  }

  Future<void> deleteDownload(String id) async {
    cancelDownload(id);
    final task = _tasks[id];
    if (task != null && task.savePath.isNotEmpty) {
      try {
        final file = File(task.savePath);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (e) {
        debugPrint('File delete error: $e');
      }
    }
    _tasks.remove(id);
    notifyListeners();
    _saveToPrefs();
  }

  Future<void> triggerSmartDownloads({
    required String currentEpisodeUrl,
    required String nextEpisodeUrl,
    required String seriesTitle,
  }) async {
    // Smart Downloads removed
    return;
  }
}
