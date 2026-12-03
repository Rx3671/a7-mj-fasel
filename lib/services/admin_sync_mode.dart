import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, debugPrint;

import 'package:fasel_plus/services/cloud_account.dart';

/// Hidden operator switch: local-only mode.
///
/// The admin writes `app/update` in Firestore (`localMode` + `localModeMessage`).
/// While it is on, the app keeps writing the same data to its local stores but
/// **does not touch Firebase**. Turning it off reconciles: every local record is
/// queued and pushed through the normal newest-wins merge, so the newer copy
/// wins on both sides.
///
/// There is no button for this in the UI; it only reacts to the remote document.
class AdminSyncMode {
  AdminSyncMode._();
  static final AdminSyncMode instance = AdminSyncMode._();

  final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);
  final ValueNotifier<String> message = ValueNotifier<String>('');

  DateTime? _lastRead;
  bool _reading = false;

  Future<void> refresh({bool force = false}) async {
    if (_reading) return;
    final last = _lastRead;
    if (!force && last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 30)) {
      return;
    }
    _reading = true;
    _lastRead = DateTime.now();
    try {
      if (!await CloudAccount.instance.init()) return;
      final snapshot = await FirebaseFirestore.instance
          .collection('app')
          .doc('update')
          .get();
      final data = snapshot.data() ?? const <String, dynamic>{};
      final wasEnabled = enabled.value;
      final nowEnabled = data['localMode'] == true;
      enabled.value = nowEnabled;
      message.value =
          (data['localModeMessage']?.toString() ?? '').trim();
      CloudAccount.instance.setLocalMode(nowEnabled);
      if (wasEnabled && !nowEnabled) {
        // The operator asked to sync again: compare and upload the newer copy.
        unawaited(CloudAccount.instance.reconcileLocalToCloud());
      }
    } catch (e) {
      debugPrint('[AdminMode] read failed: $e');
    } finally {
      _reading = false;
    }
  }
}

