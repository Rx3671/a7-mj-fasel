import 'dart:async';
import 'dart:convert';

import 'package:fasel_plus/services/subscription_access.dart';
import 'package:firebase_auth/firebase_auth.dart';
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

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async =>
      'firebase-token';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client extends http.BaseClient {
  final requests = <http.BaseRequest>[];
  bool revoked = false;
  bool removed = false;
  bool sessionConflict = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    final path = request.url.path;
    if (removed && path.endsWith('/session') && request.method == 'POST') {
      return _json(request, {'status': 'subscription_removed'}, 410);
    }
    if (path.endsWith('/session') && request.method == 'POST') {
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
      expect(jsonDecode(claim.body), isNot(contains('code')));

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
