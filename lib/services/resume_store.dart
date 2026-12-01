import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fasel_plus/services/cloud_account.dart';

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
    'at': updatedAt.toIso8601String(),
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
      updatedAt: DateTime.tryParse(raw['at']?.toString() ?? '') ?? DateTime.now(),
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
class ResumeStore {
  const ResumeStore._();

  static const String _kEntries = 'resume_entries';
  static const String _kEnabled = 'resume_enabled';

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

  /// A title counts as finished once this much or less remains.
  ///
  /// Thirteen minutes covers the credits and outro of a film or episode, so the
  /// row moves to «تمت مشاهدتها» while the viewer is still watching the tail
  /// rather than only at the very last second.
  static const Duration finishedRemaining = Duration(minutes: 13);

  /// Decides whether a position counts as watched-to-the-end.
  ///
  /// Two conditions, both required: no more than [finishedRemaining] is left,
  /// **and** the viewer is past the midpoint. Without the midpoint guard a
  /// 15-minute clip would be "finished" after five minutes of watching.
  static bool isFinishedPosition(Duration position, Duration duration) {
    if (duration <= Duration.zero) return false;
    if (position < const Duration(milliseconds: minMs)) return false;
    if (position * 2 < duration) return false;
    final remaining = duration - position;
    return remaining <= finishedRemaining;
  }

  /// Whether [entry] is close enough to the end that restarting matters.
  static bool isNearEnd(ResumeEntry entry) {
    if (entry.positionMs < minMs) return false;
    if (entry.durationMs <= 0) return false;
    return entry.fraction >= nearEndFraction;
  }

  static const int maxEntries = 60;

  static String buildKey(String title, int? season, int? episode) {
    final base = title.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    return '$base|${season ?? 0}|${episode ?? 0}';
  }

  /// Whether the feature is on. On by default.
  static Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kEnabled) ?? true;
  }

  static Future<void> setEnabled(bool on) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabled, on);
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
  }) async {
    if (title.trim().isEmpty || duration.inMilliseconds <= 0) return;

    final key = buildKey(title, season, episode);
    final entries = await _read();
    final existing = entries[key];

    // Under the five-minute mark nothing is recorded, and an entry that already
    // holds real progress is never replaced by an earlier position — rewinding
    // and closing must not erase where the viewer actually got to.
    if (position.inMilliseconds < minMs) {
      if (existing == null) return;
      if (existing.positionMs >= minMs) return;
    }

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
        ..addEntries(
          sorted.take(maxEntries).map((e) => MapEntry(e.key, e)),
        );
    }

    await _write(entries);
  }

  /// Position to resume from, or null when nothing usable is stored.
  static Future<Duration?> resumeFor({
    required String title,
    int? season,
    int? episode,
  }) async {
    if (!await isEnabled()) return null;
    final entry = (await _read())[buildKey(title, season, episode)];
    if (entry == null) return null;
    if (entry.positionMs < minMs) return null;
    if (entry.fraction >= maxFraction) return null;
    return Duration(milliseconds: entry.positionMs);
  }

  /// The stored entry for a title, regardless of resume usability (for labels).
  static Future<ResumeEntry?> entryFor({
    required String title,
    int? season,
    int? episode,
  }) async {
    final entry = (await _read())[buildKey(title, season, episode)];
    if (entry == null || entry.positionMs < minMs) return null;
    return entry;
  }

  /// Everything unfinished, newest first — the continue-watching list.
  static Future<List<ResumeEntry>> all() async {
    final entries = await _read();
    final now = DateTime.now();
    final list = entries.values
        .where((e) => e.positionMs >= minMs && !e.isFinished)
        .where((e) => now.difference(e.updatedAt) <= resumeRetention)
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  /// Drops entries past their retention window.
  ///
  /// Run on app start and before the list screens read, so storage stays small
  /// without a background job. Returns how many entries were removed.
  static Future<int> purgeExpired() async {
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

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kFinished);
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
            await prefs.setString(_kFinished, jsonEncode(kept));
          }
        }
      } catch (_) {
        // Corrupt finished store; leave it for the next write to repair.
      }
    }
    return removed;
  }
  static Future<void> remove(String key, {bool syncCloud = true}) async {
    final entries = await _read();
    if (entries.remove(key) != null) {
      await _write(entries, syncCloud: syncCloud);
    }
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kEntries);
  }

  /// Drops the finished list as well — used when a different account takes over
  /// the device, so the previous account's titles cannot leak into the new one.
  static Future<void> clearFinished() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kFinished);
  }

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
  static Future<void> markFinished({
    required String title,
    int? season,
    int? episode,
    String? posterUrl,
    String? watchUrl,
    bool isSeries = true,
    bool syncCloud = true,
  }) async {
    if (title.trim().isEmpty) return;
    final key = buildKey(title, season, episode);

    final existing = await finished();
    // The unfinished entry is removed right after this, so the playable URL and
    // poster have to be taken from it now — the finished copy outlives it.
    final fromResume = (await _read())[key];
    final previous = fromResume ??
        existing.where((e) => e.key == key).firstOrNull;
    final map = {for (final e in existing) e.key: e.toJson()}
      ..[key] = ResumeEntry(
        key: key,
        title: title.trim(),
        season: season,
        episode: episode,
        posterUrl: posterUrl ?? previous?.posterUrl,
        watchUrl: watchUrl ?? previous?.watchUrl,
        isSeries: isSeries,
        positionMs: 0,
        durationMs: 0,
        updatedAt: DateTime.now(),
      ).toJson();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kFinished, jsonEncode(map));

    // The finished-list change must reach the cloud even when no resume entry
    // existed to drop (remove() only writes when it removed something).
    if (syncCloud) CloudAccount.instance.scheduleDataSync();

    await remove(key, syncCloud: syncCloud);
  }

  /// Every finished title, newest first.
  static Future<List<ResumeEntry>> finished() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kFinished);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const [];
      final list = <ResumeEntry>[];
      decoded.forEach((k, v) {
        if (v is! Map) return;
        final e = ResumeEntry.fromJson(Map<String, dynamic>.from(v));
        if (e != null) list.add(e);
      });
      final now = DateTime.now();
      list.retainWhere(
        (e) => now.difference(e.updatedAt) <= finishedRetention,
      );
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return list;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> unmarkFinished(String key) async {
    final existing = await finished();
    final map = {for (final e in existing) e.key: e.toJson()}..remove(key);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kFinished, jsonEncode(map));
  }

  /// Restores an entry from the cloud, keeping a newer local position.
  static Future<void> restore(Map<String, dynamic> json) async {
    final entry = ResumeEntry.fromJson(json);
    if (entry == null) return;
    final existing = await _read();
    final current = existing[entry.key];
    if (current != null && current.updatedAt.isAfter(entry.updatedAt)) return;
    existing[entry.key] = entry;
    // Hydration: restoring from the cloud must not write the same data back.
    await _write(existing, syncCloud: false);
  }

  /// Restores a finished entry from the cloud.
  static Future<void> restoreFinished(Map<String, dynamic> json) async {
    final entry = ResumeEntry.fromJson(json);
    if (entry == null) return;
    await markFinished(
      title: entry.title,
      season: entry.season,
      episode: entry.episode,
      posterUrl: entry.posterUrl,
      syncCloud: false, // hydration must not write back to the cloud
    );
  }
  static Future<Map<String, ResumeEntry>> _read() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kEntries);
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
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kEntries,
      jsonEncode(entries.map((k, v) => MapEntry(k, v.toJson()))),
    );
    // Every local change schedules one coalesced cloud write. Hydration
    // passes syncCloud=false so restoring from the cloud never writes back.
    if (syncCloud) CloudAccount.instance.scheduleDataSync();
  }
}
