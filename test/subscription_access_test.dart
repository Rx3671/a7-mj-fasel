import 'dart:async';
import 'dart:convert';

import 'package:fasel_plus/services/subscription_access.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _MemorySessionStore implements SubscriptionSessionStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

class _User implements User {
  _User(this.uid);

  @override
  final String uid;

  @override
  String? get email => 'member@example.test';

  final tokenRefreshCalls = <bool>[];

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    tokenRefreshCalls.add(forceRefresh);
    return 'firebase-token';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client extends http.BaseClient {
  final requests = <http.BaseRequest>[];
  bool revoked = false;
  bool removed = false;
  bool sessionConflict = false;
  bool deviceLimit = false;
  bool accountDeleteFails = false;
  String? streamingDeviceId;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    final path = request.url.path;
    final body = request is http.Request && request.body.isNotEmpty
        ? jsonDecode(request.body) as Map<String, dynamic>
        : <String, dynamic>{};
    if (path.endsWith('/account') && request.method == 'DELETE') {
      return _json(request, {
        'status': accountDeleteFails ? 'unavailable' : 'deleted',
      }, accountDeleteFails ? 503 : 200);
    }
    if (removed && path.endsWith('/session') && request.method == 'POST') {
      return _json(request, {'status': 'subscription_removed'}, 410);
    }
    if (path.endsWith('/session') && request.method == 'POST') {
      if (deviceLimit) {
        return _json(request, {
          'status': 'device_limit',
          'devices': [
            {
              'deviceId': '11111111-1111-4111-8111-111111111111',
              'platform': 'android',
              'deviceName': 'Test phone',
              'streamingAllowed': true,
              'lastSeen': '2026-12-02T00:00:00Z',
            },
          ],
        }, 409);
      }
      if (sessionConflict) {
        return _json(request, {'status': 'other_device'}, 409);
      }
      return _json(request, {
        'sessionToken': 'a' * 43,
        'otherDeviceSignedOut': true,
        'subscription': {
          'status': 'active',
          'serverTime': '2026-12-02T00:00:00+00:00',
          'expiresAt': '2027-01-02T00:00:00+00:00',
        },
      });
    }
    if (path.endsWith('/subscription') && request.method == 'GET') {
      if (removed) {
        return _json(request, {'status': 'subscription_removed'}, 410);
      }
      if (revoked) return _json(request, {'status': 'other_device'}, 409);
      return _json(request, {
        'status': 'active',
        'serverTime': '2026-12-02T00:00:00+00:00',
        'expiresAt': '2027-01-02T00:00:00+00:00',
      });
    }
    if (path.endsWith('/devices') && request.method == 'GET') {
      return _json(request, {
        'streamingDeviceId':
            streamingDeviceId ?? '11111111-1111-4111-8111-111111111111',
        'devices': [
          {
            'deviceId': '11111111-1111-4111-8111-111111111111',
            'platform': 'android',
            'deviceName': 'Test phone',
            'streamingAllowed': true,
            'lastSeen': '2026-12-02T00:00:00Z',
          },
        ],
      });
    }
    if (path.endsWith('/devices/streaming-device') && request.method == 'PUT') {
      streamingDeviceId = body['deviceId'] as String?;
      return _json(request, {'status': 'ok'});
    }
    if (path.contains('/devices/') && request.method == 'DELETE') {
      return _json(request, {'status': 'ok'});
    }
    if (path.endsWith('/stream/lease')) {
      final leaseId = body['leaseId'] as String? ?? '';
      if (request.method == 'DELETE') {
        return _json(request, {'status': 'released'});
      }
      return _json(request, {'status': 'active', 'leaseId': leaseId});
    }
    return _json(request, {'status': 'unavailable'}, 404);
  }

  http.StreamedResponse _json(
    http.BaseRequest request,
    Map<String, Object?> value, [
    int status = 200,
  ]) => http.StreamedResponse(
    Stream.value(utf8.encode(jsonEncode(value))),
    status,
    request: request,
    headers: const {'content-type': 'application/json'},
  );
}

void main() {
  group('SubscriptionAccess.validCodeFormat', () {
    test('accepts MJTV codes and previously issued MJ codes only', () {
      expect(SubscriptionAccess.validCodeFormat('MJTV-ABCDE-12345'), isTrue);
      expect(
        SubscriptionAccess.validCodeFormat('MJTV-TRAIL-ABCD-12345'),
        isTrue,
      );
      expect(SubscriptionAccess.validCodeFormat('MJ-ABCDE-12345'), isTrue);
      expect(SubscriptionAccess.validCodeFormat('MJ-TRAIL-ABCD-12345'), isTrue);
      expect(SubscriptionAccess.validCodeFormat('MJ-TRAIL-ABCDE'), isTrue);
      expect(
        SubscriptionAccess.validCodeFormat(
          'MF-00112233445566778899AABBCCDDEEFF',
        ),
        isFalse,
      );
    });

    test('rejects malformed code group lengths', () {
      expect(SubscriptionAccess.validCodeFormat('MJ-ABCDE-123'), isFalse);
      expect(
        SubscriptionAccess.validCodeFormat('MJ-TRAIL-ABCDE-12345'),
        isFalse,
      );
      expect(SubscriptionAccess.validCodeFormat('MJ-TRAIL-ABCD-1234'), isFalse);
    });
  });

  group('SubscriptionCheck.fromJson', () {
    test('accepts active subscriptions using server timestamps', () {
      final check = SubscriptionCheck.fromJson({
        'status': 'active',
        'serverTime': '2026-12-01T00:00:00+00:00',
        'expiresAt': '2027-01-01T00:00:00+00:00',
      });

      expect(check.status, SubscriptionStatus.active);
      expect(check.validFor, const Duration(days: 31));
      expect(check.expiresAt, DateTime.utc(2027, 1, 1));
    });

    test('an expired response keeps its expiry for display', () {
      final check = SubscriptionCheck.fromJson({
        'status': 'expired',
        'serverTime': '2026-12-02T00:00:00Z',
        'expiresAt': '2026-11-30T00:00:00Z',
      });
      expect(check.status, SubscriptionStatus.expired);
      expect(check.expiresAt, DateTime.utc(2026, 11, 30));
    });

    test('fails closed for malformed or already-expired active responses', () {
      expect(
        SubscriptionCheck.fromJson({'status': 'active'}).status,
        SubscriptionStatus.unavailable,
      );
      expect(
        SubscriptionCheck.fromJson({
          'status': 'active',
          'serverTime': '2026-12-01T00:00:00Z',
          'expiresAt': '2026-11-30T00:00:00Z',
        }).status,
        SubscriptionStatus.expired,
      );
    });

    test(
      'preserves required, expired, invalid-code and device-revoked states',
      () {
        expect(
          SubscriptionCheck.fromJson({'status': 'required'}).status,
          SubscriptionStatus.required,
        );
        expect(
          SubscriptionCheck.fromJson({'status': 'expired'}).status,
          SubscriptionStatus.expired,
        );
        expect(
          SubscriptionCheck.fromJson({'status': 'invalid_code'}).status,
          SubscriptionStatus.invalidCode,
        );
        expect(
          SubscriptionCheck.fromJson({'status': 'other_device'}).status,
          SubscriptionStatus.otherDevice,
        );
      },
    );
  });

  test(
    'sends a server-compatible iOS platform when claiming a session',
    () async {
      final previousPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = previousPlatform);

      final user = _User('ios-user');
      final client = _Client();
      final access = SubscriptionAccess(
        client: client,
        store: _MemorySessionStore(),
        endpoint: 'https://example.test/mj-fasel/subscription',
        currentUid: () => user.uid,
      );
      addTearDown(access.close);

      expect(
        (await access.startSession(user)).status,
        SubscriptionStatus.active,
      );
      final request = client.requests.single as http.Request;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['platform'], 'ios');
      expect(body['deviceName'], 'iPhone أو iPad');
    },
  );

  test(
    'stores the session securely and locks on server-side device revocation',
    () async {
      final user = _User('firebase-uid');
      final store = _MemorySessionStore();
      final client = _Client();
      final access = SubscriptionAccess(
        client: client,
        store: store,
        endpoint: 'https://example.test/mj-fasel/subscription',
        currentUid: () => user.uid,
      );
      addTearDown(access.close);

      final sessions = await Future.wait([
        access.startSession(user),
        access.startSession(user),
      ]);
      final session = sessions.first;
      expect(sessions, hasLength(2));
      expect(session.status, SubscriptionStatus.active);
      expect(session.otherDeviceSignedOut, isTrue);
      expect(
        client.requests.where(
          (request) => request.url.path.endsWith('/session'),
        ),
        hasLength(1),
      );

      final claim = client.requests.single as http.Request;
      expect(claim.headers['Authorization'], 'Bearer firebase-token');
      expect(claim.headers['X-MJ-Email'], 'member@example.test');
      final claimBody = jsonDecode(claim.body) as Map<String, dynamic>;
      expect(claimBody['email'], 'member@example.test');
      expect(claimBody, isNot(contains('code')));

      final token = store.values['mj_fasel_session_v1_${user.uid}'];
      expect(token, 'a' * 43);
      expect(
        store.values['mj_fasel_device_v1'],
        matches(
          RegExp(
            r'^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$',
          ),
        ),
      );

      final allowed = await access.status(user);
      expect(allowed.status, SubscriptionStatus.active);
      final statusRequest = client.requests.last;
      expect(
        statusRequest.url.toString(),
        'https://example.test/mj-fasel/subscription',
      );
      expect(statusRequest.headers['X-MJ-Session'], token);
      expect(
        statusRequest.headers['X-MJ-Device-ID'],
        store.values['mj_fasel_device_v1'],
      );
      expect(statusRequest.headers['X-MJ-Email'], 'member@example.test');
      expect(statusRequest.headers['Authorization'], 'Bearer firebase-token');

      client.revoked = true;
      expect(
        (await access.status(user)).status,
        SubscriptionStatus.otherDevice,
      );
      expect(await access.hasSession(user), isTrue);
    },
  );

  test(
    'account deletion forces fresh auth and clears MJ tokens only on success',
    () async {
      final user = _User('delete-user');
      final store = _MemorySessionStore()
        ..values['mj_fasel_session_v1_${user.uid}'] = 'session-token'
        ..values['mj_fasel_code_v1_${user.uid}'] = 'MJTV-ABCDE-12345'
        ..values['mj_fasel_stream_lease_v1_${user.uid}'] = 'lease-token';
      final client = _Client();
      final access = SubscriptionAccess(
        client: client,
        store: store,
        endpoint: 'https://example.test/mj-fasel/subscription',
        currentUid: () => user.uid,
      );
      addTearDown(access.close);

      expect(await access.deleteAccount(user), isTrue);
      expect(user.tokenRefreshCalls.last, isTrue);
      final request = client.requests.single as http.Request;
      expect(request.method, 'DELETE');
      expect(request.url.path, '/mj-fasel/account');
      expect(request.headers['Authorization'], 'Bearer firebase-token');
      expect(request.headers['X-MJ-Email'], 'member@example.test');
      expect(store.values, isEmpty);
    },
  );

  test(
    'failed account deletion preserves local MJ credentials for retry',
    () async {
      final user = _User('delete-retry-user');
      final store = _MemorySessionStore()
        ..values['mj_fasel_session_v1_${user.uid}'] = 'session-token';
      final client = _Client()..accountDeleteFails = true;
      final access = SubscriptionAccess(
        client: client,
        store: store,
        endpoint: 'https://example.test/mj-fasel/subscription',
        currentUid: () => user.uid,
      );
      addTearDown(access.close);

      expect(await access.deleteAccount(user), isFalse);
      expect(store.values['mj_fasel_session_v1_${user.uid}'], 'session-token');
    },
  );

  test('maps a session conflict to the explicit other-device state', () async {
    final user = _User('conflicted-user');
    final store = _MemorySessionStore();
    final client = _Client()..sessionConflict = true;
    final access = SubscriptionAccess(
      client: client,
      store: store,
      endpoint: 'https://example.test/mj-fasel/subscription',
      currentUid: () => user.uid,
    );
    addTearDown(access.close);

    final result = await access.startSession(user);

    expect(result.status, SubscriptionStatus.otherDevice);
    expect(await access.hasSession(user), isFalse);
  });

  test(
    'device limit returns device choices and replacement enrolls explicitly',
    () async {
      final user = _User('device-limit-user');
      final store = _MemorySessionStore();
      final client = _Client()..deviceLimit = true;
      final access = SubscriptionAccess(
        client: client,
        store: store,
        endpoint: 'https://example.test/mj-fasel/subscription',
        currentUid: () => user.uid,
      );
      addTearDown(access.close);

      final limited = await access.startSession(user);
      expect(limited.status, SubscriptionStatus.deviceLimit);
      expect(limited.devices, hasLength(1));
      expect(limited.devices.single.name, 'Test phone');
      expect(await access.hasSession(user), isFalse);

      client.deviceLimit = false;
      const replaceId = '11111111-1111-4111-8111-111111111111';
      final replaced = await access.startSession(
        user,
        replaceDeviceId: replaceId,
      );
      expect(replaced.status, SubscriptionStatus.active);
      final request = client.requests.last as http.Request;
      expect(jsonDecode(request.body)['replaceDeviceId'], replaceId);
      expect(await access.hasSession(user), isTrue);
    },
  );

  test(
    'device management and stream lease use the authenticated session',
    () async {
      final user = _User('device-api-user');
      final store = _MemorySessionStore();
      final client = _Client();
      final access = SubscriptionAccess(
        client: client,
        store: store,
        endpoint: 'https://example.test/mj-fasel/subscription',
        currentUid: () => user.uid,
      );
      addTearDown(access.close);

      final devicesBeforeSession = await access.devices(user);
      expect(devicesBeforeSession?.ok, isTrue);
      final devicesRequest = client.requests.last as http.Request;
      expect(devicesRequest.url.path, '/mj-fasel/devices');
      expect(devicesRequest.headers.containsKey('X-MJ-Session'), isFalse);

      await access.startSession(user);
      final devices = await access.devices(user);
      expect(devices?.ok, isTrue);
      expect(devices?.devices.single.isStreamingDevice, isTrue);
      expect(
        await access.selectStreamingDevice(user, devices!.devices.single.id),
        isTrue,
      );
      expect(
        await access.removeDevice(user, devices.devices.single.id),
        isTrue,
      );

      final lease = await access.startStream(user);
      expect(lease.allowed, isTrue);
      expect(lease.leaseId, matches(RegExp(r'^[a-f0-9-]{36}$')));
      final leaseRequest = client.requests.last as http.Request;
      expect(leaseRequest.url.path, '/mj-fasel/stream/lease');
      expect(leaseRequest.headers['X-MJ-Session'], 'a' * 43);
      expect(jsonDecode(leaseRequest.body)['leaseId'], lease.leaseId);
      expect(await access.renewStream(user, lease.leaseId!), isTrue);
      expect(await access.stopStream(user, lease.leaseId!), isTrue);
    },
  );

  test(
    'clears cached code and asks for a new code after admin deletion',
    () async {
      final user = _User('removed-user');
      final store = _MemorySessionStore()
        ..values['mj_fasel_code_v1_${user.uid}'] = 'MJ-AAAAA-BBBBB';
      final client = _Client()..removed = true;
      final access = SubscriptionAccess(
        client: client,
        store: store,
        endpoint: 'https://example.test/mj-fasel/subscription',
        currentUid: () => user.uid,
      );
      addTearDown(access.close);

      final check = await access.startSession(user);

      expect(check.status, SubscriptionStatus.required);
      expect(store.values.containsKey('mj_fasel_code_v1_${user.uid}'), isFalse);
      expect(
        store.values.containsKey('mj_fasel_session_v1_${user.uid}'),
        isFalse,
      );
    },
  );

  test(
    'clears an existing session after the server reports deletion',
    () async {
      final user = _User('removed-session-user');
      final store = _MemorySessionStore()
        ..values['mj_fasel_code_v1_${user.uid}'] = 'MJ-AAAAA-BBBBB'
        ..values['mj_fasel_session_v1_${user.uid}'] = 'a' * 43;
      final client = _Client()..removed = true;
      final access = SubscriptionAccess(
        client: client,
        store: store,
        endpoint: 'https://example.test/mj-fasel/subscription',
        currentUid: () => user.uid,
      );
      addTearDown(access.close);

      final check = await access.status(user);

      expect(check.status, SubscriptionStatus.required);
      expect(store.values.containsKey('mj_fasel_code_v1_${user.uid}'), isFalse);
      expect(
        store.values.containsKey('mj_fasel_session_v1_${user.uid}'),
        isFalse,
      );
    },
  );
}
