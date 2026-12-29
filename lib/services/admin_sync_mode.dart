import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, debugPrint;
import 'package:http/http.dart' as http;

import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/subscription_access.dart';

/// Operator switches read from the **subscription admin dashboard**.
///
/// * `localMode` — keep writing locally, never touch Firebase.
/// * `accountSyncEnabled` — allow the manual "sync with account" action in the
///   backup screen. Off means the button is disabled with a reason.
///
/// There is no switch for either in the app UI; it only reacts to the server
/// command.
class AdminSyncMode {
  static const Duration _readTimeout = Duration(minutes: 30);

  AdminSyncMode._();
  static final AdminSyncMode instance = AdminSyncMode._();

  final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);
  final ValueNotifier<String> message = ValueNotifier<String>('');

  /// Operator permission for the manual account sync (default allowed, so an
  /// older server that does not send the key keeps working).
  final ValueNotifier<bool> accountSync = ValueNotifier<bool>(true);

  DateTime? _lastRead;
  bool _reading = false;

  Future<void> refresh({bool force = false}) async {
    if (_reading) return;
    final last = _lastRead;
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 30)) {
      return;
    }
    _reading = true;
    _lastRead = DateTime.now();
    try {
      final values = await _readFromServer() ?? await _readFromFirestore();
      if (values == null) return;
      _apply(values.$1, values.$2, values.$3);
    } catch (e) {
      debugPrint('[AdminMode] read failed: $e');
    } finally {
      _reading = false;
    }
  }

  void _apply(bool nowEnabled, String text, bool syncAllowed) {
    final wasEnabled = enabled.value;
    enabled.value = nowEnabled;
    message.value = text;
    accountSync.value = syncAllowed;
    CloudAccount.instance.setLocalMode(nowEnabled);
    if (wasEnabled && !nowEnabled) {
      // The operator asked to sync again: compare and upload the newer copy.
      unawaited(CloudAccount.instance.reconcileLocalToCloud());
    }
  }

  /// Subscription server `/settings` is the primary source (admin dashboard).
  Future<(bool, String, bool)?> _readFromServer() async {
    final endpoint = Uri.tryParse(SubscriptionAccess.endpoint);
    if (endpoint == null || endpoint.host.isEmpty) return null;
    final settings = endpoint.replace(
      path: endpoint.path.replaceFirst(RegExp(r'/subscription$'), '/settings'),
    );
    final response = await http
        .get(settings, headers: const {'Accept': 'application/json'})
        .timeout(_readTimeout);
    if (response.statusCode != 200) return null;
    final body = jsonDecode(response.body);
    if (body is! Map) return null;
    return (
      body['localMode'] == true,
      (body['localModeMessage']?.toString() ?? '').trim(),
      body['accountSyncEnabled'] != false,
    );
  }

  /// Older installs only had the Firestore document; keep reading it as a
  /// fallback so the command keeps working before the server is updated.
  Future<(bool, String, bool)?> _readFromFirestore() async {
    if (!await CloudAccount.instance.init()) return null;
    final snapshot = await FirebaseFirestore.instance
        .collection('app')
        .doc('update')
        .get();
    final data = snapshot.data() ?? const <String, dynamic>{};
    return (
      data['localMode'] == true,
      (data['localModeMessage']?.toString() ?? '').trim(),
      data['accountSyncEnabled'] != false,
    );
  }
}
