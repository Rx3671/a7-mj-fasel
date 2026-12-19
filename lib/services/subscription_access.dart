import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

enum SubscriptionStatus {
  active,
  required,
  expired,
  invalidCode,
  otherDevice,
  unavailable,
}

class SubscriptionCheck {
  const SubscriptionCheck(
    this.status, {
    this.validFor = Duration.zero,
    this.otherDeviceSignedOut = false,
    this.expiresAt,
    this.isTrial = false,
  });

  factory SubscriptionCheck.fromJson(Map<String, dynamic> body) {
    final expiresAt = DateTime.tryParse(body['expiresAt']?.toString() ?? '');
    switch (body['status']) {
      case 'active':
        final serverTime = DateTime.tryParse(
          body['serverTime']?.toString() ?? '',
        );
        final expiration =
            expiresAt ?? DateTime.tryParse(body['expiresAt']?.toString() ?? '');
        if (serverTime == null || expiration == null) {
          return const SubscriptionCheck(SubscriptionStatus.unavailable);
        }
        final remaining = expiration.difference(serverTime);
        if (remaining <= Duration.zero) {
          return SubscriptionCheck(
            SubscriptionStatus.expired,
            expiresAt: expiration,
          );
        }
        return SubscriptionCheck(
          SubscriptionStatus.active,
          validFor: remaining,
          expiresAt: expiration,
          isTrial: body['trial'] == true,
        );
      case 'required':
        return const SubscriptionCheck(SubscriptionStatus.required);
      case 'expired':
        return SubscriptionCheck(
          SubscriptionStatus.expired,
          expiresAt: expiresAt,
          isTrial: body['trial'] == true,
        );
      case 'invalid_code':
        return const SubscriptionCheck(SubscriptionStatus.invalidCode);
      case 'other_device':
        return const SubscriptionCheck(SubscriptionStatus.otherDevice);
      default:
        return const SubscriptionCheck(SubscriptionStatus.unavailable);
    }
  }

  final SubscriptionStatus status;
  final Duration validFor;
  final bool otherDeviceSignedOut;

  /// End of the subscription as reported by the server, when it sent one.
  final DateTime? expiresAt;

  /// True when the active/last code was a short trial (server-provided).
  final bool isTrial;
}

/// The token is a bearer credential; never store it in SharedPreferences.
abstract class SubscriptionSessionStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureSubscriptionSessionStore implements SubscriptionSessionStore {
  const SecureSubscriptionSessionStore();
  static const _secure = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _secure.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _secure.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _secure.delete(key: key);
}

class SubscriptionAccess {
  SubscriptionAccess({
    http.Client? client,
    SubscriptionSessionStore? store,
    String? endpoint,
    String? Function()? currentUid,
  }) : _client = client ?? http.Client(),
       _store = store ?? const SecureSubscriptionSessionStore(),
       _configuredEndpoint = endpoint,
       _currentUid = currentUid ?? _firebaseUid;

  // An explicit release configuration is required. A missing URL does not
  // provide server-enforced authorization over the external media provider.
  static const endpoint = String.fromEnvironment(
    'MJ_FASEL_SUBSCRIPTION_URL',
    defaultValue: 'https://84.13.153.108.sslip.io/mj-fasel/subscription',
  );
  static bool get configured => endpoint.isNotEmpty;

  static const _deviceKey = 'mj_fasel_device_v1';
  static String _sessionKey(String uid) => 'mj_fasel_session_v1_$uid';
  static String _codeKey(String uid) => 'mj_fasel_code_v1_$uid';
  final http.Client _client;
  final SubscriptionSessionStore _store;
  final String? _configuredEndpoint;
  final String? Function() _currentUid;
  static String? _firebaseUid() => FirebaseAuth.instance.currentUser?.uid;
  static final Map<String, Future<SubscriptionCheck>> _sessionStarts = {};

  Uri? _endpoint() {
    final uri = Uri.tryParse(_configuredEndpoint ?? endpoint);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    if (!path.endsWith('/subscription')) return null;
    return uri.replace(path: path);
  }

  Uri _sessionUrl(Uri endpoint) => endpoint.replace(
    path: endpoint.path.replaceFirst(RegExp(r'/subscription$'), '/session'),
  );

  String _platform() =>
      defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'other';

  String _newDeviceId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<String> _deviceId() async {
    final existing = await _store.read(_deviceKey);
    if (existing != null &&
        RegExp(
          r'^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$',
        ).hasMatch(existing)) {
      return existing;
    }
    final value = _newDeviceId();
    await _store.write(_deviceKey, value);
    return value;
  }

  /// Call only after an explicit successful login or initial registration.
  /// Never claim a new session on an old device after it receives otherDevice.
  Future<SubscriptionCheck> startSession(User user) {
    final pending = _sessionStarts[user.uid];
    if (pending != null) return pending;
    final operation = _startSession(user);
    _sessionStarts[user.uid] = operation;
    return operation.whenComplete(() {
      if (identical(_sessionStarts[user.uid], operation)) {
        _sessionStarts.remove(user.uid);
      }
    });
  }

  static bool validCodeFormat(String code) => RegExp(
    r'^(?:MF-[A-F0-9]{32}|MJ-(?:TRAIL-[A-Z0-9]{5}|[A-Z0-9]{5}-[A-Z0-9]{5}))$',
  ).hasMatch(code);

  Future<SubscriptionCheck> _startSession(User user) => _claimSession(user);

  Future<SubscriptionCheck> _claimSession(
    User user, {
    String? legacyCode,
  }) async {
    const unavailable = SubscriptionCheck(SubscriptionStatus.unavailable);
    final endpoint = _endpoint();
    final email = user.email?.trim().toLowerCase();
    if (endpoint == null || email == null || email.isEmpty) return unavailable;
    if (_currentUid() != user.uid) return unavailable;
    try {
      return await (() async {
        final deviceId = await _deviceId();
        final body = <String, Object?>{
          'email': email,
          'code': ?legacyCode,
          'deviceId': deviceId,
          'platform': _platform(),
          'deviceName': _platform() == 'ios' ? 'iPhone' : '',
        };
        final url = _sessionUrl(endpoint);
        var response = await _send('POST', url, user: user, body: body);
        // Older subscription servers require an already redeemed code.
        if (legacyCode == null &&
            (response?.statusCode == 400 || response?.statusCode == 422)) {
          final savedCode = await _store.read(_codeKey(user.uid));
          if (savedCode == null || savedCode.isEmpty) return unavailable;
          body['code'] = savedCode;
          response = await _send('POST', url, user: user, body: body);
        }
        if (response == null) return unavailable;
        final result = response.body;
        if (response.statusCode == 410 &&
            result?['status'] == 'subscription_removed') {
          await _clearSubscription(user);
          return const SubscriptionCheck(SubscriptionStatus.required);
        }
        if (response.statusCode == 422 && result?['status'] == 'invalid_code') {
          return const SubscriptionCheck(SubscriptionStatus.invalidCode);
        }
        if (response.statusCode == 409 && result?['status'] == 'other_device') {
          return const SubscriptionCheck(SubscriptionStatus.otherDevice);
        }
        if (response.statusCode != 200) return unavailable;
        final token = result?['sessionToken'];
        final subscription = result?['subscription'];
        if (token is! String ||
            !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(token) ||
            subscription is! Map<String, dynamic> ||
            _currentUid() != user.uid) {
          return unavailable;
        }
        final check = SubscriptionCheck.fromJson(subscription);
        if (check.status == SubscriptionStatus.unavailable) return check;
        await _store.write(_sessionKey(user.uid), token);
        if (legacyCode != null && check.status == SubscriptionStatus.active) {
          await _store.write(_codeKey(user.uid), legacyCode);
        }
        return SubscriptionCheck(
          check.status,
          validFor: check.validFor,
          otherDeviceSignedOut: result?['otherDeviceSignedOut'] == true,
          expiresAt: check.expiresAt,
          isTrial: check.isTrial,
        );
      })().timeout(const Duration(seconds: 8));
    } on Exception {
      return unavailable;
    }
  }

  Future<bool> hasSession(User user) async {
    try {
      return (await _store.read(_sessionKey(user.uid)))?.isNotEmpty == true;
    } on Exception {
      return false;
    }
  }

  Future<SubscriptionCheck> status(User user) => _request(user);

  Future<SubscriptionCheck> redeem(User user, String code) async {
    final normalized = code.trim().toUpperCase();
    if (!validCodeFormat(normalized)) {
      return const SubscriptionCheck(SubscriptionStatus.invalidCode);
    }
    if (normalized.startsWith('MJ-')) {
      if (await hasSession(user)) {
        final current = await status(user);
        if (current.status == SubscriptionStatus.otherDevice ||
            current.status == SubscriptionStatus.unavailable) {
          return current;
        }
      }
      return _claimSession(user, legacyCode: normalized);
    }
    if (!await hasSession(user)) {
      final session = await startSession(user);
      if (!await hasSession(user)) return session;
    }
    return _request(user, code: normalized);
  }

  Future<SubscriptionCheck> _request(User user, {String? code}) async {
    const unavailable = SubscriptionCheck(SubscriptionStatus.unavailable);
    final endpoint = _endpoint();
    final email = user.email?.trim().toLowerCase();
    if (endpoint == null || email == null || email.isEmpty) return unavailable;
    try {
      return await (() async {
        final token = await _store.read(_sessionKey(user.uid));
        if (token == null || token.isEmpty) {
          return const SubscriptionCheck(SubscriptionStatus.required);
        }
        final response = await _send(
          code == null ? 'GET' : 'POST',
          code == null
              ? endpoint
              : endpoint.replace(path: '${endpoint.path}/redeem'),
          user: user,
          body: code == null ? null : {'code': code},
          sessionToken: token,
          deviceId: await _deviceId(),
          email: email,
        );
        if (response == null) return unavailable;
        if (response.statusCode == 410 &&
            response.body?['status'] == 'subscription_removed') {
          await _clearSubscription(user);
          return const SubscriptionCheck(SubscriptionStatus.required);
        }
        if (response.statusCode == 409 &&
            response.body?['status'] == 'other_device') {
          if (await _store.read(_sessionKey(user.uid)) != token) {
            return unavailable;
          }
          return const SubscriptionCheck(SubscriptionStatus.otherDevice);
        }
        if (response.statusCode == 422 &&
            response.body?['status'] == 'invalid_code') {
          return const SubscriptionCheck(SubscriptionStatus.invalidCode);
        }
        if (response.statusCode != 200 || response.body == null) {
          return unavailable;
        }
        return SubscriptionCheck.fromJson(response.body!);
      })().timeout(const Duration(seconds: 8));
    } on Exception {
      return unavailable;
    }
  }

  Future<void> _clearSubscription(User user) async {
    try {
      await _store.delete(_sessionKey(user.uid));
      await _store.delete(_codeKey(user.uid));
    } on Exception {
      // Continue to the required-code state even if secure storage is locked.
    }
  }

  Future<void> forgetSession(User? user) async {
    if (user == null) return;
    try {
      await _store.delete(_sessionKey(user.uid));
    } on Exception {
      // A rejected server session still remains denied server-side.
    }
  }

  Future<void> endSession(User? user) async {
    if (user == null) return;
    try {
      final pending = _sessionStarts[user.uid];
      if (pending != null) await pending;
      final token = await _store.read(_sessionKey(user.uid));
      final endpoint = _endpoint();
      if (token != null && endpoint != null) {
        await _send(
          'DELETE',
          _sessionUrl(endpoint),
          user: user,
          sessionToken: token,
          deviceId: await _deviceId(),
          email: user.email?.trim().toLowerCase(),
        ).timeout(const Duration(seconds: 5));
      }
    } on Exception {
      // Network failure must not prevent local sign-out.
    } finally {
      try {
        await _store.delete(_sessionKey(user.uid));
      } on Exception {
        // Local Firebase sign-out must still proceed if secure storage is locked.
      }
    }
  }

  Future<({int statusCode, Map<String, dynamic>? body})?> _send(
    String method,
    Uri uri, {
    required User user,
    Map<String, Object?>? body,
    String? sessionToken,
    String? deviceId,
    String? email,
  }) async {
    final idToken = await user.getIdToken();
    if (idToken == null || idToken.isEmpty) return null;
    final request = http.Request(method, uri)
      ..followRedirects = false
      ..headers['Accept'] = 'application/json'
      ..headers['Authorization'] = 'Bearer $idToken';
    if (email != null && email.isNotEmpty) {
      request.headers['X-MJ-Email'] = email;
    }
    if (sessionToken != null && deviceId != null) {
      request.headers['X-MJ-Device-ID'] = deviceId;
      request.headers['X-MJ-Session'] = sessionToken;
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final response = await _client.send(request);
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > 8192) return null;
      bytes.addAll(chunk);
    }
    if (bytes.isEmpty) return (statusCode: response.statusCode, body: null);
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      return (
        statusCode: response.statusCode,
        body: decoded is Map<String, dynamic> ? decoded : null,
      );
    } on FormatException {
      return (statusCode: response.statusCode, body: null);
    }
  }

  void close() => _client.close();
}
