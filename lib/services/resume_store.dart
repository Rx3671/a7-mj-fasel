import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/playback_sync_policy.dart';
import 'package:fasel_plus/services/playback_sync_queue.dart';

/// One saved playback position.
///
/// The whole identity of what is playing is stored, not just a timestamp, so a
/// resume is always matched against the *same* title, season and episode.
class ResumeEntry {
  const ResumeEntry({
    required this.key,
    required this.title,
    required this.positionMs,
    required this.durationMs,
    required this.updatedAt,
    this.season,
    this.episode,
    this.posterUrl,
    this.watchUrl,
    this.isSeries = true,
  });

  /// Stable identity: normalized title + season + episode.
  final String key;
  final String title;
  final int? season;
  final int? episode;
  final String? posterUrl;

  /// Where the item is played. Without it the home card can only open the
  /// details page instead of resuming the exact episode.
  final String? watchUrl;

  /// Series vs film, so a resumed film is not opened as an episode.
  final bool isSeries;
  final int positionMs;
  final int durationMs;
  final DateTime updatedAt;

  double get fraction =>
      durationMs <= 0 ? 0 : (positionMs / durationMs).clamp(0.0, 1.0);

  bool get isFinished => fraction >= 0.95;
  bool get isFinishedRemoval => durationMs < 0;

  Map<String, dynamic> toJson() => {
    'key': key,
    'title': title,
    'season': season,
    'episode': episode,
    'poster': posterUrl,
    'url': watchUrl,
    'series': isSeries,
    'pos': positionMs,
    'dur': durationMs,
    'at': updatedAt.toUtc().toIso8601String(),
  };

  static ResumeEntry? fromJson(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final key = raw['key']?.toString();
    final title = raw['title']?.toString();
    if (key == null || title == null) return null;
    return ResumeEntry(
      key: key,
      title: title,
      season: (raw['season'] as num?)?.toInt(),
      episode: (raw['episode'] as num?)?.toInt(),
      posterUrl: raw['poster']?.toString(),
      watchUrl: raw['url']?.toString(),
      // Absent in records written before the field existed: those were all
      // series episodes.
      isSeries: raw['series'] as bool? ?? true,
      positionMs: (raw['pos'] as num?)?.toInt() ?? 0,
      durationMs: (raw['dur'] as num?)?.toInt() ?? 0,
      updatedAt:
          DateTime.tryParse(raw['at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// Local "continue watching" store.
///
/// Independent of the transport account and of faselplus.ac: positions live in
/// the app's own preferences and are matched locally before playback starts.
///
/// Rules that keep it useful rather than annoying:
/// * a title seen past [maxFraction] later restarts from zero,
/// * a position under [minMs] is not offered (nothing to resume yet),
/// * the store is capped at [maxEntries], oldest dropped first.
///
/// Cloud mirroring is deliberately *not* triggered here on every tick. A
/// progress save only appends to the durable upload queue
/// ([PlaybackSyncQueue]); the cloud write happens when playback stops or the app
/// leaves the foreground, and not before [PlaybackSyncPolicy.watchedFloor].
class ResumeStore {
  const ResumeStore._();

  static const String _kEntries = 'resume_entries';
  static const String _kEnabled = 'resume_enabled';
  static final _changes = StreamController<void>.broadcast();
  static Stream<void> get changes => _changes.stream;
  static Future<void> _pendingWrite = Future.value();

  static Future<T> _mutate<T>(Future<T> Function() update) {
    final next = _pendingWrite.then((_) => update());
    _pendingWrite = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  /// Waits until all local mutations for the current account have finished.
  static Future<void> flushPendingWrites() => _pendingWrite;

  /// Below this the stored position is meaningless.
  /// How far into a title the viewer must be before it counts as progress.
  ///
  /// One minute. Five was too strict: a viewer who watched a couple of minutes
  /// saw an empty «متابعة المشاهدة» row and nothing reached the cloud, which
  /// looked like the feature was broken. The finished rule still requires passing
  /// the midpoint, so a short clip cannot be marked finished from this.
  static const int minMs = 60 * 1000;

  /// Above this the title counts as finished and restarts from zero.
  static const double maxFraction = 0.95;

  /// Above this fraction the stored position is "on the edge of finishing":
  /// the player asks whether to continue or restart instead of deciding alone.
  static const double nearEndFraction = 0.90;

  /// A title counts as finished once this share of it was watched.
  ///
  /// No service publishes a percentage; the field settles on a window before
  /// the end instead. The comparable rules found:
  /// * Netflix raises the prompt when the credits start (server-side markers)
  ///   and post-play jumps 15 s later.
  /// * Google Cast requires the up-next prompt at least 30 s before the end, or
  ///   at the credits start.
  /// * Emby Web's native fallback is 30 / 35 / 40 s before the end by duration.
  /// * Plex marks an item watched at a configurable threshold capped at 95 %,
  ///   or from credits markers.
  /// * Trakt counts an episode watched at 80 %.
  ///
  /// 95 % is the highest official threshold (Plex) and the practical equivalent
  /// of the credits window: about two minutes on a 42-minute episode, one
  /// minute on a 22-minute one, and 4.5 minutes on a 90-minute film. It is not
  /// late like 98 % (which left the confirmation to the final seconds) and not
  /// early like 80 % (which cuts into the episode). Reaching the real end always
  /// counts, even when the advertised duration is longer than the last frame.
  static const double finishedFraction = 0.95;

  /// Decides whether a position counts as watched-to-the-end.
  ///
  /// At least one minute must be watched (so opening a title never counts) and
  /// the position must pass [finishedFraction]. Reaching the end of the stream
  /// always counts, even if the duration metadata is slightly off.
  static bool isFinishedPosition(Duration position, Duration duration) {
    if (duration <= Duration.zero) return false;
    if (position < const Duration(milliseconds: minMs)) return false;
    if (position >= duration) return true;
    return position.inMilliseconds / duration.inMilliseconds >=
        finishedFraction;
  }

  /// Whether [entry] is close enough to the end that restarting matters.
  static bool isNearEnd(ResumeEntry entry) {
    if (entry.positionMs < minMs) return false;
    if (entry.durationMs <= 0) return false;
    return entry.fraction >= nearEndFraction;
  }

  /// Position to record for a playback that has just ended.
  ///
  /// Completion wins over the metadata: some HLS streams advertise more runtime
  /// than their last frame, so the real end can be under [finishedFraction] and
  /// would otherwise be stored as an unfinished resume point.
  static Duration savedEndPosition({
    required bool completed,
    required Duration position,
    required Duration duration,
  }) {
    if (completed && duration > Duration.zero) return duration;
    return position;
  }

  /// Position from which the player may offer the next episode.
  ///
  /// It is [finishedFraction] of the duration — the same point that counts the
  /// title as watched — so the hint can never appear mid-episode. (The player
  /// used `1 - finishedFraction` here once; that put the cue at 3 % and showed
  /// «الحلقة التالية» after the first few seconds or after any seek.)
  static Duration nextEpisodeCue(Duration duration) {
    if (duration <= Duration.zero) return Duration.zero;
    return Duration(
      milliseconds: (duration.inMilliseconds * finishedFraction).ceil(),
    );
  }

  static const int maxEntries = 60;

  static String buildKey(String title, int? season, int? episode) {
    final base = title.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    return '$base|${season ?? 0}|${episode ?? 0}';
  }

  static String? _watchIdentity(String? url) {
    if (url == null || url.trim().isEmpty) return null;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.path.isEmpty) return null;
    final query = uri.queryParameters;
    final keys = query.keys.toList()..sort();
    return Uri(
      path: uri.path.startsWith('/') ? uri.path : '/${uri.path}',
      queryParameters: {for (final key in keys) key: query[key]!},
    ).toString();
  }

  static String _entryKey(
    String title,
    int? season,
    int? episode,
    String? watchUrl,
    bool isSeries,
  ) {
    final key = buildKey(title, season, episode);
    final url = _watchIdentity(watchUrl);
    return isSeries && (season == null || episode == null) && url != null
        ? '$key|$url'
        : key;
  }

  /// Whether the feature is on. On by default.
  static Future<bool> isEnabled() async {
    final key = AccountDataScope.key(_kEnabled);
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(key) ?? true;
  }

  static Future<void> setEnabled(bool on) async {
    final key = AccountDataScope.key(_kEnabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, on);
  }

  /// Saves a position, replacing the previous one for the same key.
  static Future<void> save({
    required String title,
    int? season,
    int? episode,
    String? posterUrl,
    String? watchUrl,
    bool isSeries = true,
    required Duration position,
    required Duration duration,
  }) => _mutate(() async {
    if (title.trim().isEmpty || duration.inMilliseconds <= 0) return;

    final key = _entryKey(title, season, episode, watchUrl, isSeries);
    final entries = await _read();
    final existing = entries[key];

    // Ignore startup and seeks into the first minute, including after replay
    // clears its previous position.
    if (position.inMilliseconds < minMs) return;

    entries[key] = ResumeEntry(
      key: key,
      title: title.trim(),
      season: season,
      episode: episode,
      posterUrl: posterUrl ?? existing?.posterUrl,
      watchUrl: watchUrl ?? existing?.watchUrl,
      isSeries: isSeries,
      positionMs: position.inMilliseconds,
      durationMs: duration.inMilliseconds,
      updatedAt: DateTime.now(),
    );

    if (entries.length > maxEntries) {
      final sorted = entries.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      entries
        ..clear()
        ..addEntries(sorted.take(maxEntries).map((e) => MapEntry(e.key, e)));
    }

    // Local write first (fast, always), then the upload queue. The cloud is not
    // touched here: that is what keeps a two-hour film at a handful of writes.
    await _write(entries, syncCloud: false);
    // Watching a finished title again moves it out of «تمت المشاهدة» as soon as
    // the new position is below the finished threshold.
    await _clearFinishedMarker(key);
    final entry = entries[key];
    if (entry != null &&
        PlaybackSyncPolicy.shouldQueueProgress(entry.positionMs)) {
      await PlaybackSyncQueue.instance.put(
        kind: PlaybackSyncQueue.kindResume,
        entryKey: entry.key,
        entry: entry.toJson(),
      );
    }
  });

  /// Newest record whose stored watch URL is the same page, ignoring the title
  /// spelling, season and episode.
  ///
  /// Some entry points (a server-provided continue-watching card, a weekly
  /// episode card) open the player with a cleaned title or without episode
  /// markers, and the title-keyed lookup then missed the saved time. The watch
  /// URL is the record's real identity, so it is the last-resort lookup.
  static Future<ResumeEntry?> entryForWatchUrl(String? watchUrl) async {
    final url = _watchIdentity(watchUrl);
    if (url == null) return null;
    ResumeEntry? best;
    for (final entry in (await _read()).values) {
      if (entry.positionMs < minMs || entry.isFinished) continue;
      if (_watchIdentity(entry.watchUrl) != url) continue;
      if (best == null || entry.updatedAt.isAfter(best.updatedAt)) {
        best = entry;
      }
    }
    return best;
  }

  /// Position to resume from, or null when nothing usable is stored.
  static Future<Duration?> resumeFor({
    required String title,
    int? season,
    int? episode,
    String? watchUrl,
    bool isSeries = true,
  }) async {
    if (!await isEnabled()) return null;
    final entry = await entryFor(
      title: title,
      season: season,
      episode: episode,
      watchUrl: watchUrl,
      isSeries: isSeries,
    );
    if (entry == null) return null;
    if (entry.fraction >= maxFraction) return null;
    return Duration(milliseconds: entry.positionMs);
  }

  /// The stored entry for a title, regardless of resume usability (for labels).
  static Future<ResumeEntry?> entryFor({
    required String title,
    int? season,
    int? episode,
    String? watchUrl,
    bool isSeries = true,
    bool includeRemoval = false,
  }) async {
    final entries = await _read();
    final key = _entryKey(title, season, episode, watchUrl, isSeries);
    var entry = entries[key];
    final url = _watchIdentity(watchUrl);
    if (entry == null && url != null) {
      for (final candidate in entries.values) {
        if (candidate.isSeries != isSeries ||
            _watchIdentity(candidate.watchUrl) != url ||
            (season != null &&
                candidate.season != null &&
                candidate.season != season) ||
            (episode != null &&
                candidate.episode != null &&
                candidate.episode != episode)) {
          continue;
        }
        if (entry == null || candidate.updatedAt.isAfter(entry.updatedAt)) {
          entry = candidate;
        }
      }
    }
    if (includeRemoval) {
      final completed = (await _readFinished())[key];
      if (completed != null &&
          !completed.isFinishedRemoval &&
          (entry == null || completed.updatedAt.isAfter(entry.updatedAt))) {
        return completed;
      }
      if (entry?.positionMs == 0) return entry;
    }
    if (entry == null || entry.positionMs < minMs) return null;
    return entry;
  }

  /// Everything unfinished, newest first — the continue-watching list.
  static Future<List<ResumeEntry>> all() async {
    final entries = await _read();
    final now = DateTime.now();
    final list =
        entries.values
            .where((e) => e.positionMs >= minMs && !e.isFinished)
            .where((e) => now.difference(e.updatedAt) <= resumeRetention)
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  /// Includes removal records so a stale device cannot restore deleted progress.
  static Future<List<ResumeEntry>> forSync() async {
    final cutoff = DateTime.now().subtract(resumeRetention);
    return (await _read()).values
        .where((entry) => entry.updatedAt.isAfter(cutoff))
        .toList();
  }

  /// Drops entries past their retention window.
  ///
  /// Run on app start and before the list screens read, so storage stays small
  /// without a background job. Returns how many entries were removed.
  static Future<int> purgeExpired() => _mutate(() async {
    final now = DateTime.now();
    var removed = 0;

    final entries = await _read();
    final keptEntries = <String, ResumeEntry>{};
    entries.forEach((key, entry) {
      if (now.difference(entry.updatedAt) > resumeRetention) {
        removed++;
      } else {
        keptEntries[key] = entry;
      }
    });
    if (keptEntries.length != entries.length) await _write(keptEntries);

    final finishedKey = AccountDataScope.key(_kFinished);
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(finishedKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final kept = <String, dynamic>{};
          decoded.forEach((k, v) {
            if (v is! Map) return;
            final e = ResumeEntry.fromJson(Map<String, dynamic>.from(v));
            if (e == null) return;
            if (now.difference(e.updatedAt) > finishedRetention) {
              removed++;
            } else {
              kept[k.toString()] = v;
            }
          });
          if (kept.length != decoded.length) {
            await prefs.setString(finishedKey, jsonEncode(kept));
          }
        }
      } catch (_) {
        // Corrupt finished store; leave it for the next write to repair.
      }
    }
    return removed;
  });
  static Future<void> remove(String key, {bool syncCloud = true}) =>
      _mutate(() => _remove(key, syncCloud: syncCloud));

  static Future<void> _remove(String key, {required bool syncCloud}) async {
    final entries = await _read();
    final previous = entries[key];
    if (previous == null || previous.positionMs == 0) return;
    entries[key] = ResumeEntry(
      key: key,
      title: previous.title,
      season: previous.season,
      episode: previous.episode,
      watchUrl: previous.watchUrl,
      isSeries: previous.isSeries,
      positionMs: 0,
      durationMs: 0,
      updatedAt: DateTime.now(),
    );
    await _write(entries, syncCloud: syncCloud);
    if (syncCloud) {
      final tombstone = entries[key];
      if (tombstone != null) {
        await PlaybackSyncQueue.instance.put(
          kind: PlaybackSyncQueue.kindResume,
          entryKey: key,
          entry: tombstone.toJson(),
        );
      }
    }
  }

  static Future<void> clear() => _mutate(() async {
    final entriesKey = AccountDataScope.key(_kEntries);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(entriesKey);
    // The cloud queue belongs to the same account: leaving it behind would
    // upload the previous account's titles after a switch.
    await PlaybackSyncQueue.instance.clearEntries();
    _changes.add(null);
  });

  /// Drops the finished list as well — used when a different account takes over
  /// the device, so the previous account's titles cannot leak into the new one.
  static Future<void> clearFinished() => _mutate(() async {
    final finishedKey = AccountDataScope.key(_kFinished);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(finishedKey);
  });

  // ── Finished ("تمت مشاهدتها") ────────────────────────────────────────────

  static const String _kFinished = 'finished_entries';

  /// Retention for continue-watching entries: purged after this long without
  /// a play, so the local store (and its cloud mirror) does not grow forever.
  static const Duration resumeRetention = Duration(days: 35);

  /// Retention for finished titles.
  static const Duration finishedRetention = Duration(days: 20);

  /// Human-readable retention, for the list screens' notice label.
  static int get resumeRetentionDays => resumeRetention.inDays;
  static int get finishedRetentionDays => finishedRetention.inDays;

  /// Marks a title as finished and drops its resume point.
  ///
  /// The final position and duration are kept on the finished record so the
  /// player can offer «تكملة» the next time the title is opened instead of only
  /// «من البداية».
  static Future<void> markFinished({
    required String title,
    int? season,
    int? episode,
    String? posterUrl,
    String? watchUrl,
    bool isSeries = true,
    Duration? position,
    Duration? duration,
    bool syncCloud = true,
  }) => _mutate(() async {
    if (title.trim().isEmpty) return;
    final key = _entryKey(title, season, episode, watchUrl, isSeries);

    final map = await _readFinished();
    // The unfinished entry is removed right after this, so the playable URL and
    // poster have to be taken from it now — the finished copy outlives it.
    final fromResume = (await _read())[key];
    final previous = fromResume ?? map[key];
    map[key] = ResumeEntry(
      key: key,
      title: title.trim(),
      season: season,
      episode: episode,
      posterUrl: posterUrl ?? previous?.posterUrl,
      watchUrl: watchUrl ?? previous?.watchUrl,
      isSeries: isSeries,
      positionMs: position?.inMilliseconds ?? previous?.positionMs ?? 0,
      durationMs: duration?.inMilliseconds ?? previous?.durationMs ?? 0,
      updatedAt: DateTime.now(),
    );
    await _writeFinished(map);
    final finishedEntry = map[key];
    if (finishedEntry != null) {
      await PlaybackSyncQueue.instance.put(
        kind: PlaybackSyncQueue.kindFinished,
        entryKey: key,
        entry: finishedEntry.toJson(),
      );
    }
    await _remove(key, syncCloud: false);
    if (syncCloud) {
      CloudAccount.instance.scheduleDataSync(watchlistChanged: false);
    }
  });

  /// Every finished title, newest first.
  static Future<List<ResumeEntry>> finished() async => (await finishedForSync())
      .where((entry) => !entry.isFinishedRemoval)
      .toList();

  static Future<List<ResumeEntry>> finishedForSync() async =>
      (await _readFinished()).values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  /// The completion record for one title, or null when it is not finished.
  ///
  /// The player uses this before playback starts: a finished title gets the
  /// «تكمل أم تعيد من البداية؟» prompt instead of silently restarting.
  static Future<ResumeEntry?> finishedEntryFor({
    required String title,
    int? season,
    int? episode,
    String? watchUrl,
    bool isSeries = true,
  }) async {
    final map = await _readFinished();
    final key = _entryKey(title, season, episode, watchUrl, isSeries);
    final direct = map[key];
    if (direct != null) return direct.isFinishedRemoval ? null : direct;

    final url = _watchIdentity(watchUrl);
    if (url == null) return null;
    ResumeEntry? match;
    for (final candidate in map.values) {
      if (candidate.isFinishedRemoval || candidate.isSeries != isSeries) {
        continue;
      }
      if (_watchIdentity(candidate.watchUrl) != url) continue;
      if (season != null &&
          candidate.season != null &&
          candidate.season != season) {
        continue;
      }
      if (episode != null &&
          candidate.episode != null &&
          candidate.episode != episode) {
        continue;
      }
      if (match == null || candidate.updatedAt.isAfter(match.updatedAt)) {
        match = candidate;
      }
    }
    return match;
  }

  /// Drops a completion marker when the same title is being watched again.
  ///
  /// A removal marker (duration −1) is stored and queued so other devices also
  /// stop showing it as finished; the title returns to «متابعة المشاهدة» once
  /// the new position passes the one-minute floor.
  static Future<void> _clearFinishedMarker(String key) async {
    final map = await _readFinished();
    final existing = map[key];
    if (existing == null || existing.isFinishedRemoval) return;
    map[key] = ResumeEntry(
      key: key,
      title: existing.title,
      season: existing.season,
      episode: existing.episode,
      posterUrl: existing.posterUrl,
      watchUrl: existing.watchUrl,
      isSeries: existing.isSeries,
      positionMs: 0,
      durationMs: -1,
      updatedAt: DateTime.now(),
    );
    await _writeFinished(map);
    await PlaybackSyncQueue.instance.put(
      kind: PlaybackSyncQueue.kindFinished,
      entryKey: key,
      entry: map[key]!.toJson(),
    );
  }

  static Future<Map<String, ResumeEntry>> _readFinished() async {
    final finishedKey = AccountDataScope.key(_kFinished);
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(finishedKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final entries = <String, ResumeEntry>{};
      final cutoff = DateTime.now().subtract(finishedRetention);
      decoded.forEach((k, v) {
        if (v is! Map) return;
        final e = ResumeEntry.fromJson(Map<String, dynamic>.from(v));
        if (e != null && e.updatedAt.isAfter(cutoff)) entries[e.key] = e;
      });
      return entries;
    } catch (_) {
      return {};
    }
  }

  static Future<void> _writeFinished(Map<String, ResumeEntry> entries) async {
    final finishedKey = AccountDataScope.key(_kFinished);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      finishedKey,
      jsonEncode(entries.map((key, entry) => MapEntry(key, entry.toJson()))),
    );
  }

  static Future<void> unmarkFinished(String key) => _mutate(() async {
    final entries = await _readFinished();
    final previous = entries[key];
    if (previous == null || previous.isFinishedRemoval) return;
    entries[key] = ResumeEntry(
      key: key,
      title: previous.title,
      positionMs: 0,
      durationMs: -1,
      updatedAt: DateTime.now(),
    );
    await _writeFinished(entries);
    final tombstone = entries[key];
    if (tombstone != null) {
      await PlaybackSyncQueue.instance.put(
        kind: PlaybackSyncQueue.kindFinished,
        entryKey: key,
        entry: tombstone.toJson(),
      );
    }
    CloudAccount.instance.scheduleDataSync(watchlistChanged: false);
  });

  /// Restores an entry from the cloud, keeping a newer local position.
  static Future<void> restore(Map<String, dynamic> json) => _mutate(() async {
    final entry = ResumeEntry.fromJson(json);
    if (entry == null) return;
    final existing = await _read();
    final current = existing[entry.key];
    if (current != null && !entry.updatedAt.isAfter(current.updatedAt)) return;
    final completed = (await finished())
        .where((e) => e.key == entry.key)
        .firstOrNull;
    if (completed != null && completed.updatedAt.isAfter(entry.updatedAt)) {
      return;
    }
    existing[entry.key] = entry;
    // Hydration: restoring from the cloud must not write the same data back.
    await _write(existing, syncCloud: false);
  });

  /// Restores a finished entry from the cloud.
  static Future<void> restoreFinished(Map<String, dynamic> json) =>
      _mutate(() async {
        final entry = ResumeEntry.fromJson(json);
        if (entry == null) return;
        final completed = await _readFinished();
        final current = completed[entry.key];
        if (current == null || entry.updatedAt.isAfter(current.updatedAt)) {
          completed[entry.key] = entry;
          await _writeFinished(completed);
        }
        final latest = completed[entry.key]!;
        if (latest.isFinishedRemoval) return;
        final entries = await _read();
        final resume = entries[entry.key];
        if (resume != null && !resume.updatedAt.isAfter(latest.updatedAt)) {
          entries.remove(entry.key);
          await _write(entries, syncCloud: false);
        }
      });
  static Future<Map<String, ResumeEntry>> _read() async {
    final entriesKey = AccountDataScope.key(_kEntries);
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(entriesKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, ResumeEntry>{};
      decoded.forEach((k, v) {
        if (v is! Map) return;
        final e = ResumeEntry.fromJson(Map<String, dynamic>.from(v));
        if (e != null) out[k.toString()] = e;
      });
      return out;
    } catch (e) {
      debugPrint('[Resume] read failed: $e');
      return {};
    }
  }

  static Future<void> _write(
    Map<String, ResumeEntry> entries, {
    bool syncCloud = true,
  }) async {
    final entriesKey = AccountDataScope.key(_kEntries);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      entriesKey,
      jsonEncode(entries.map((k, v) => MapEntry(k, v.toJson()))),
    );
    _changes.add(null);
    // Every local change schedules one coalesced cloud write. Hydration
    // passes syncCloud=false so restoring from the cloud never writes back.
    if (syncCloud) {
      CloudAccount.instance.scheduleDataSync(watchlistChanged: false);
    }
  }
}
