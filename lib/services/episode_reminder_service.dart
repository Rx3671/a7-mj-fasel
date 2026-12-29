import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as timezone_data;
import 'package:timezone/timezone.dart' as timezone;

import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/series_schedule_service.dart';

/// Persisted reminder state for one series on one weekly airing day.
class EpisodeReminder {
  const EpisodeReminder({
    required this.id,
    required this.title,
    required this.episode,
    required this.posterUrl,
    required this.seriesUrl,
    required this.weekday,
    required this.enabled,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final String episode;
  final String posterUrl;
  final String seriesUrl;
  final int weekday;
  final bool enabled;
  final DateTime updatedAt;

  factory EpisodeReminder.fromSchedule(
    SeriesScheduleEntry entry, {
    required bool enabled,
    DateTime? updatedAt,
  }) => EpisodeReminder(
    id: entry.id,
    title: entry.title,
    episode: entry.episode,
    posterUrl: entry.posterUrl,
    seriesUrl: entry.seriesUrl,
    weekday: entry.weekday,
    enabled: enabled,
    updatedAt: updatedAt ?? DateTime.now().toUtc(),
  );

  factory EpisodeReminder.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    final title = json['title']?.toString() ?? '';
    final weekday = (json['weekday'] as num?)?.toInt() ?? 0;
    return EpisodeReminder(
      id: id,
      title: title,
      episode: json['episode']?.toString() ?? '',
      posterUrl: json['posterUrl']?.toString() ?? '',
      seriesUrl: json['seriesUrl']?.toString() ?? '',
      weekday: weekday,
      enabled: json['enabled'] == true,
      updatedAt:
          DateTime.tryParse(json['updatedAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'episode': episode,
    'posterUrl': posterUrl,
    'seriesUrl': seriesUrl,
    'weekday': weekday,
    'enabled': enabled,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  SeriesScheduleEntry get scheduleEntry => SeriesScheduleEntry(
    id: id,
    title: SeriesScheduleService.cleanSeriesTitle(title),
    episode: episode,
    posterUrl: posterUrl,
    seriesUrl: seriesUrl,
    weekday: weekday,
  );
}

/// Local-first weekly reminders mirrored to the signed-in viewer's Firestore
/// user document. Notifications are scheduled by the OS, not by a background
/// Dart process, so they can fire while the app is closed.
class EpisodeReminderService {
  EpisodeReminderService._();

  static final EpisodeReminderService instance = EpisodeReminderService._();

  static const String _localKey = 'episode_reminders_v1';
  static const String _cloudField = 'episodeReminders';
  static const int reminderHour = 9;
  static const int reminderMinute = 0;
  static const String _channelId = 'weekly_episode_reminders';

  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();
  Future<void>? _initializing;
  Future<void> _pendingLocalWrite = Future<void>.value();
  bool _timezoneReady = false;
  final Set<String> _legacyReminderIdsToCancel = {};

  bool get supportsLocalNotifications =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  /// Ask only after the viewer explicitly enables a series bell.
  Future<bool> requestNotificationPermission() async {
    if (!supportsLocalNotifications) return false;

    try {
      await _initializeNotifications();
      if (defaultTargetPlatform == TargetPlatform.android) {
        final android = _notifications
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        // Android versions before API 33 do not need the runtime prompt.
        return await android?.requestNotificationsPermission() ?? true;
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        return await _notifications
                .resolvePlatformSpecificImplementation<
                  IOSFlutterLocalNotificationsPlugin
                >()
                ?.requestPermissions(alert: true, badge: false, sound: true) ??
            false;
      }
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        return await _notifications
                .resolvePlatformSpecificImplementation<
                  MacOSFlutterLocalNotificationsPlugin
                >()
                ?.requestPermissions(alert: true, badge: false, sound: true) ??
            false;
      }
    } catch (error) {
      debugPrint('[EpisodeReminder] permission request failed: $error');
    }
    return false;
  }

  /// Opens operating-system notification settings only after an explicit tap.
  Future<void> openNotificationSettings() async {
    if (!supportsLocalNotifications) return;
    try {
      await _initializeNotifications();
      await _notifications.openAppNotificationSettings();
    } catch (error) {
      debugPrint(
        '[EpisodeReminder] opening notification settings failed: $error',
      );
    }
  }

  /// Loads local state, merges a cloud copy when available, then repairs the
  /// operating-system schedules for reminders already enabled on this device.
  Future<List<EpisodeReminder>> loadAndSync() async {
    var records = await _readLocal();
    final remote = await _readCloud();
    if (remote != null) {
      // Re-read inside the serialized mutation so a tap made while the cloud
      // request was in flight cannot be overwritten by an older local snapshot.
      records = await _mutateLocal(() async {
        final latestLocal = await _readLocal();
        final merged = _merge(latestLocal, remote);
        await _writeLocal(merged);
        return merged;
      });
      unawaited(_writeCloud(records));
    } else if (_legacyReminderIdsToCancel.isNotEmpty) {
      records = await _mutateLocal(() async {
        final latestLocal = await _readLocal();
        final normalized = _merge(latestLocal, records);
        await _writeLocal(normalized);
        return normalized;
      });
    }

    if (supportsLocalNotifications) {
      try {
        await _initializeNotifications();
        await _cancelMigratedReminderNotifications();
        for (final reminder in records.values) {
          try {
            if (reminder.enabled) {
              await _schedule(reminder);
            } else {
              await _cancel(reminder.id);
            }
          } catch (error) {
            debugPrint(
              '[EpisodeReminder] schedule restore failed for ${reminder.id}: $error',
            );
          }
        }
      } catch (error) {
        debugPrint('[EpisodeReminder] notifications unavailable: $error');
      }
    }
    return records.values.toList(growable: false);
  }

  /// Cancels OS notifications before switching local account namespaces. The
  /// stored reminder choices remain with the old account and are rescheduled if
  /// that account signs in again on this device.
  Future<void> cancelCurrentScopeNotifications() async {
    if (!supportsLocalNotifications) return;
    await _pendingLocalWrite;
    final records = await _readLocal();
    if (records.values.every((reminder) => !reminder.enabled)) return;
    try {
      await _initializeNotifications();
      await _cancelMigratedReminderNotifications();
      for (final reminder in records.values.where((item) => item.enabled)) {
        await _cancel(reminder.id);
      }
    } catch (error) {
      debugPrint(
        '[EpisodeReminder] account-switch cancellation failed: $error',
      );
    }
  }

  /// Clears local reminder data after the account itself has been deleted.
  Future<void> clearCurrentScopeReminders() async {
    await cancelCurrentScopeNotifications();
    await _mutateLocal(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(AccountDataScope.key(_localKey));
    });
  }

  /// Stores locally first. A cloud sync is best effort and never blocks the UI.
  Future<void> setReminder(
    SeriesScheduleEntry entry, {
    required bool enabled,
  }) async {
    late final Map<String, EpisodeReminder> records;
    final reminder = EpisodeReminder.fromSchedule(entry, enabled: enabled);
    await _mutateLocal(() async {
      records = await _readLocal();
      records[entry.id] = reminder;
      await _writeLocal(records);
    });

    if (supportsLocalNotifications) {
      try {
        await _initializeNotifications();
        await _cancelMigratedReminderNotifications();
        if (enabled) {
          await _schedule(reminder);
        } else {
          await _cancel(reminder.id);
        }
      } catch (error) {
        debugPrint('[EpisodeReminder] schedule update failed: $error');
      }
    }
    unawaited(_writeCloud(records));
  }

  Future<T> _mutateLocal<T>(Future<T> Function() update) {
    final next = _pendingLocalWrite.then((_) => update());
    _pendingLocalWrite = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  Future<Map<String, EpisodeReminder>> _readLocal() async {
    await AccountDataScope.initialize();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(AccountDataScope.key(_localKey));
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return _decodeRows(decoded);
    } catch (error) {
      debugPrint('[EpisodeReminder] local data could not be read: $error');
      return {};
    }
  }

  Future<void> _writeLocal(Map<String, EpisodeReminder> records) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      AccountDataScope.key(_localKey),
      jsonEncode({
        for (final row in records.entries) row.key: row.value.toJson(),
      }),
    );
  }

  Future<User?> _signedInOwner() async {
    await AccountDataScope.initialize();
    final cloud = CloudAccount.instance;
    if (!await cloud.init() || !cloud.enabled || cloud.localMode) return null;
    final user = cloud.auth.currentUser;
    final owner = AccountDataScope.owner?.trim().toLowerCase();
    if (owner == null ||
        owner.isEmpty ||
        owner != user?.email?.trim().toLowerCase()) {
      return null;
    }
    return user;
  }

  Future<Map<String, EpisodeReminder>?> _readCloud() async {
    try {
      final user = await _signedInOwner();
      if (user == null) return null;
      final owner = AccountDataScope.owner;
      final snapshot = await CloudAccount.instance.firestore
          .collection('users')
          .doc(user.uid)
          .get()
          .timeout(const Duration(seconds: 4));
      if (AccountDataScope.owner != owner ||
          CloudAccount.instance.auth.currentUser?.uid != user.uid) {
        return null;
      }
      return _decodeRows(snapshot.data()?[_cloudField]);
    } catch (error) {
      debugPrint('[EpisodeReminder] cloud read deferred: $error');
      return null;
    }
  }

  Future<void> _writeCloud(Map<String, EpisodeReminder> local) async {
    try {
      final user = await _signedInOwner();
      if (user == null) return;
      final cloud = CloudAccount.instance;
      final owner = AccountDataScope.owner;
      final document = cloud.firestore.collection('users').doc(user.uid);
      await cloud.firestore
          .runTransaction((transaction) async {
            final snapshot = await transaction.get(document);
            if (AccountDataScope.owner != owner ||
                cloud.auth.currentUser?.uid != user.uid ||
                cloud.localMode) {
              return;
            }
            final merged = _merge(
              local,
              _decodeRows(snapshot.data()?[_cloudField]),
            );
            transaction.set(document, {
              _cloudField: {
                for (final row in merged.entries) row.key: row.value.toJson(),
              },
              'updatedAt': FieldValue.serverTimestamp(),
            }, SetOptions(merge: true));
          })
          .timeout(const Duration(seconds: 8));
    } catch (error) {
      debugPrint('[EpisodeReminder] cloud write deferred: $error');
    }
  }

  Map<String, EpisodeReminder> _decodeRows(Object? raw) {
    if (raw is! Map) return {};
    final result = <String, EpisodeReminder>{};
    for (final value in raw.values) {
      if (value is! Map) continue;
      try {
        final decoded = EpisodeReminder.fromJson(
          Map<String, dynamic>.from(value),
        );
        if (decoded.id.isEmpty ||
            decoded.title.isEmpty ||
            decoded.weekday < DateTime.monday ||
            decoded.weekday > DateTime.sunday) {
          continue;
        }
        final stableId = decoded.seriesUrl.trim().isEmpty
            ? decoded.id
            : SeriesScheduleEntry.create(
                title: decoded.title,
                episode: decoded.episode,
                posterUrl: decoded.posterUrl,
                seriesUrl: decoded.seriesUrl,
                weekday: decoded.weekday,
              ).id;
        if (stableId != decoded.id) {
          _legacyReminderIdsToCancel.add(decoded.id);
        }
        final reminder = stableId == decoded.id
            ? decoded
            : EpisodeReminder(
                id: stableId,
                title: decoded.title,
                episode: decoded.episode,
                posterUrl: decoded.posterUrl,
                seriesUrl: decoded.seriesUrl,
                weekday: decoded.weekday,
                enabled: decoded.enabled,
                updatedAt: decoded.updatedAt,
              );
        final existing = result[stableId];
        if (existing == null ||
            reminder.updatedAt.isAfter(existing.updatedAt)) {
          result[stableId] = reminder;
        }
      } catch (_) {
        // Ignore a corrupt row without losing other reminders.
      }
    }
    return result;
  }

  Future<void> _cancelMigratedReminderNotifications() async {
    if (_legacyReminderIdsToCancel.isEmpty) return;
    for (final legacyId in _legacyReminderIdsToCancel.toList()) {
      try {
        await _cancel(legacyId);
        _legacyReminderIdsToCancel.remove(legacyId);
      } catch (error) {
        debugPrint(
          '[EpisodeReminder] legacy notification cleanup deferred: $error',
        );
      }
    }
  }

  Map<String, EpisodeReminder> _merge(
    Map<String, EpisodeReminder> local,
    Map<String, EpisodeReminder> remote,
  ) {
    final merged = <String, EpisodeReminder>{...remote};
    for (final entry in local.entries) {
      final existing = merged[entry.key];
      if (existing == null ||
          entry.value.updatedAt.isAfter(existing.updatedAt)) {
        merged[entry.key] = entry.value;
      }
    }
    return merged;
  }

  Future<void> _initializeNotifications() =>
      _initializing ??= _initialize().whenComplete(() => _initializing = null);

  Future<void> _initialize() async {
    await _initializeTimezone();
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/launcher_icon'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
      macOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    );
    await _notifications.initialize(settings: settings);
  }

  Future<void> _initializeTimezone() async {
    if (_timezoneReady) return;
    timezone_data.initializeTimeZones();
    try {
      final current = await FlutterTimezone.getLocalTimezone();
      timezone.setLocalLocation(timezone.getLocation(current.identifier));
    } catch (error) {
      // MJTV's primary market is Saudi Arabia; this is a safe market fallback
      // only when the native timezone plug-in cannot return an IANA zone.
      debugPrint('[EpisodeReminder] timezone fallback to Asia/Riyadh: $error');
      timezone.setLocalLocation(timezone.getLocation('Asia/Riyadh'));
    }
    _timezoneReady = true;
  }

  Future<void> _schedule(EpisodeReminder reminder) async {
    final id = _notificationId(reminder.id);
    final now = timezone.TZDateTime.now(timezone.local);
    final daysUntil = ((reminder.weekday - now.weekday + 7) % 7).toInt();
    var first = timezone.TZDateTime(
      timezone.local,
      now.year,
      now.month,
      now.day,
      reminderHour,
      reminderMinute,
    ).add(Duration(days: daysUntil));
    if (!first.isAfter(now)) first = first.add(const Duration(days: 7));

    final details = NotificationDetails(
      android: const AndroidNotificationDetails(
        _channelId,
        'مواعيد الحلقات',
        channelDescription: 'تذكير في يوم عرض المسلسل الذي تتابعه',
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: const DarwinNotificationDetails(
        presentAlert: true,
        presentSound: true,
      ),
      macOS: const DarwinNotificationDetails(
        presentAlert: true,
        presentSound: true,
      ),
    );
    await _notifications.zonedSchedule(
      id: id,
      title: 'حلقة جديدة اليوم',
      body: reminder.episode.isEmpty
          ? 'حان موعد عرض ${reminder.title}'
          : '${reminder.title} — ${reminder.episode}',
      scheduledDate: first,
      notificationDetails: details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
      payload: reminder.seriesUrl,
    );
  }

  Future<void> _cancel(String reminderId) async {
    await _notifications.cancel(id: _notificationId(reminderId));
  }

  static int _notificationId(String id) => int.parse(
    sha256.convert(utf8.encode(id)).toString().substring(0, 7),
    radix: 16,
  );
}
