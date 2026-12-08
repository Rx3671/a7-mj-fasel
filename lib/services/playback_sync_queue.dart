import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fasel_plus/services/account_data_scope.dart';

/// One local record still waiting to reach the cloud.
class QueuedPlayback {
  const QueuedPlayback({
    required this.seq,
    required this.kind,
    required this.entryKey,
    required this.entry,
  });

  /// Monotonic order of the enqueue. The cloud sync remembers the sequence it
  /// captured and clears only entries up to it, so a position saved while the
  /// transaction was running is never dropped from the queue unsynced.
  final int seq;
  final String kind;
  final String entryKey;
  final Map<String, dynamic> entry;

  String get storageKey => '$kind|$entryKey';

  Map<String, dynamic> toJson() => {
    'seq': seq,
    'kind': kind,
    'key': entryKey,
    'entry': entry,
  };

  static QueuedPlayback? fromJson(String storageKey, Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final seq = (map['seq'] as num?)?.toInt();
    final kind = map['kind']?.toString();
    final payload = map['entry'];
    if (seq == null || kind == null || payload is! Map) return null;
    final storedKey = map['key']?.toString();
    final entryKey = storedKey != null && storedKey.isNotEmpty
        ? storedKey
        : _keyFromStorage(storageKey, kind);
    if (entryKey.isEmpty) return null;
    return QueuedPlayback(
      seq: seq,
      kind: kind,
      entryKey: entryKey,
      entry: Map<String, dynamic>.from(payload),
    );
  }

  static String _keyFromStorage(String storageKey, String kind) {
    final prefix = '$kind|';
    return storageKey.startsWith(prefix)
        ? storageKey.substring(prefix.length)
        : '';
  }
}

/// Durable upload queue for playback time.
///
/// `ResumeStore` stays the source of truth for what the viewer has watched and
/// what the UI shows. This queue only tracks what still has to be mirrored to
/// Firestore, in a single local preferences record
/// ([PlaybackSyncQueue.prefsKey], a file in the app sandbox):
///
/// * the record is written locally before the cloud is considered, so a process
///   kill, a dead battery or a force-quit only loses the playback between two
///   local saves,
/// * a successful cloud sync clears exactly the entries it uploaded, and the
///   record is removed once it is empty — that is the operating contract: local
///   write is fast, the cloud catches up on events,
/// * Firestore is never touched while the queue is empty, so a foreground, a
///   re-render or a hydration cannot cost a write.
///
/// Storage goes through `SharedPreferences` on purpose: the same store the
/// position itself uses, so the queue write is one cheap local write and never
/// depends on a platform path, and the whole record is replaced atomically.
class PlaybackSyncQueue {
  PlaybackSyncQueue._();

  /// Instance used by the stores. Tests replace it through [resetForTest].
  static PlaybackSyncQueue instance = PlaybackSyncQueue._();

  static const String prefsKey = 'playback_sync_pending_v1';
  static const int schemaVersion = 1;

  static const String kindResume = 'resume';
  static const String kindFinished = 'finished';

  /// Upper bound for the pending record. The queue only records "something
  /// changed", so dropping the oldest entries is safe: the store still holds
  /// every position and the next sync writes the whole store anyway.
  static const int maxEntries = 120;

  final Map<String, QueuedPlayback> _items = {};
  int _seq = 0;
  bool _loaded = false;
  Future<void>? _loading;
  Future<void> _writeChain = Future<void>.value();
  String? _accountKey;
  String get _storageKey => _accountKey ??= AccountDataScope.key(prefsKey);

  /// Sequence of the newest queued entry. Callers capture it before building a
  /// cloud write and pass it to [clearUpTo] afterwards.
  Future<int> get seq async {
    await _ensureLoaded();
    return _seq;
  }

  /// Whether anything still has to reach the cloud.
  Future<bool> get hasPending async {
    await _ensureLoaded();
    return _items.isNotEmpty;
  }

  /// Starts a fresh in-memory queue after the selected account changes.
  static void resetForAccountChange() {
    instance = PlaybackSyncQueue._();
  }

  /// Resets the singleton. Test-only.
  @visibleForTesting
  static void resetForTest() {
    instance = PlaybackSyncQueue._();
  }

  /// Waits for a load or queued preference write already in progress.
  Future<void> flush() async {
    await _loading;
    await _writeChain;
  }

  Future<void> _ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    final key = _storageKey;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final storedSeq = (decoded['seq'] as num?)?.toInt() ?? 0;
      if (storedSeq > _seq) _seq = storedSeq;
      final items = decoded['items'];
      if (items is! Map) return;
      items.forEach((key, value) {
        final item = QueuedPlayback.fromJson(key.toString(), value);
        if (item == null) return;
        _items[item.storageKey] = item;
        if (item.seq > _seq) _seq = item.seq;
      });
    } catch (e) {
      // A corrupt queue is disposable: the position itself lives in
      // ResumeStore, so the next save rebuilds the pending record.
      debugPrint('[PlaybackQueue] load failed: $e');
    } finally {
      _loaded = true;
    }
  }

  /// Queues one entry and returns its sequence number.
  Future<int> put({
    required String kind,
    required String entryKey,
    required Map<String, dynamic> entry,
  }) async {
    await _ensureLoaded();
    _seq += 1;
    _items['$kind|$entryKey'] = QueuedPlayback(
      seq: _seq,
      kind: kind,
      entryKey: entryKey,
      entry: Map<String, dynamic>.from(entry),
    );
    _trim();
    await _persist();
    return _seq;
  }

  /// Queues several entries with a single local write.
  Future<void> putAll(
    Iterable<({String kind, String entryKey, Map<String, dynamic> entry})>
    items,
  ) async {
    await _ensureLoaded();
    var changed = false;
    for (final item in items) {
      _seq += 1;
      _items['${item.kind}|${item.entryKey}'] = QueuedPlayback(
        seq: _seq,
        kind: item.kind,
        entryKey: item.entryKey,
        entry: Map<String, dynamic>.from(item.entry),
      );
      changed = true;
    }
    if (changed) {
      _trim();
      await _persist();
    }
  }

  void _trim() {
    if (_items.length <= maxEntries) return;
    final ordered = _items.entries.toList()
      ..sort((a, b) => a.value.seq.compareTo(b.value.seq));
    for (final entry in ordered.take(_items.length - maxEntries)) {
      _items.remove(entry.key);
    }
  }

  /// Removes the entries the cloud accepted. Anything queued after the captured
  /// [seq] — a save that happened while the transaction was running — stays.
  Future<void> clearUpTo(int seq) async {
    await _ensureLoaded();
    final before = _items.length;
    _items.removeWhere((_, item) => item.seq <= seq);
    if (_items.length != before) await _persist();
  }

  /// Drops everything (account switch, sign-out, local data reset) but keeps the
  /// sequence counter moving so a stale sync cannot mistake new work for old.
  Future<void> clearEntries() async {
    await _ensureLoaded();
    final hadItems = _items.isNotEmpty;
    _items.clear();
    if (hadItems) await _persist();
  }

  /// Entries currently waiting, for debugging and tests.
  Future<List<QueuedPlayback>> get pending async {
    await _ensureLoaded();
    return _items.values.toList();
  }

  Future<void> _persist() {
    // Errors are swallowed on purpose: the position itself is already safe in
    // ResumeStore, and playback must never fail because the queue could not be
    // written. The next save retries.
    final next = _writeChain.then((_) => _writeNow()).catchError((Object e) {
      debugPrint('[PlaybackQueue] write failed: $e');
    });
    _writeChain = next;
    return next;
  }

  Future<void> _writeNow() async {
    final key = _storageKey;
    final prefs = await SharedPreferences.getInstance();
    if (_items.isEmpty) {
      // The queue is empty: nothing is left to upload, so the local record is
      // removed instead of staying behind as an empty shell.
      await prefs.remove(key);
      return;
    }
    final payload = jsonEncode({
      'v': schemaVersion,
      'seq': _seq,
      'items': {
        for (final item in _items.entries) item.key: item.value.toJson(),
      },
    });
    await prefs.setString(key, payload);
  }
}
