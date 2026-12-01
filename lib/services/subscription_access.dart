import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

enum SubscriptionStatus { active, required, expired, invalidCode, unavailable }

class SubscriptionCheck {
  const SubscriptionCheck(this.status, {this.validFor = Duration.zero});

  factory SubscriptionCheck.fromJson(Map<String, dynamic> body) {
    switch (body['status']) {
      case 'active':
        final serverTime = DateTime.tryParse(
          body['serverTime']?.toString() ?? '',
        );
        final expiration = DateTime.tryParse(
          body['expiresAt']?.toString() ?? '',
        );
        if (serverTime == null || expiration == null) {
          return const SubscriptionCheck(SubscriptionStatus.unavailable);
        }
        final remaining = expiration.difference(serverTime);
        if (remaining <= Duration.zero) {
          return const SubscriptionCheck(SubscriptionStatus.expired);
        }
        return SubscriptionCheck(
          SubscriptionStatus.active,
          validFor: remaining,
        );
      case 'required':
        return const SubscriptionCheck(SubscriptionStatus.required);
      case 'expired':
        return const SubscriptionCheck(SubscriptionStatus.expired);
      case 'invalid_code':
        return const SubscriptionCheck(SubscriptionStatus.invalidCode);
      default:
        return const SubscriptionCheck(SubscriptionStatus.unavailable);
    }
  }

  final SubscriptionStatus status;
  final Duration validFor;
}

class SubscriptionAccess {
  SubscriptionAccess({http.Client? client}) : _client = client ?? http.Client();

  // Enabled on builds configured for the license service.
  static const endpoint = String.fromEnvironment('MJ_FASEL_SUBSCRIPTION_URL');
  static bool get configured => endpoint.isNotEmpty;

  final http.Client _client;

  Future<SubscriptionCheck> status(User user) => _request(user);

  Future<SubscriptionCheck> redeem(User user, String code) =>
      _request(user, code: code);

  Future<SubscriptionCheck> _request(User user, {String? code}) async {
    const unavailable = SubscriptionCheck(SubscriptionStatus.unavailable);
    final uri = Uri.tryParse(endpoint);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return unavailable;
    }
    final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    final target = uri.replace(path: code == null ? path : '$path/redeem');

    try {
      return await (() async {
        final token = await user.getIdToken();
        if (token == null || token.isEmpty) return unavailable;
        final request = http.Request(code == null ? 'GET' : 'POST', target)
          ..followRedirects = false
          ..headers['Accept'] = 'application/json'
          ..headers['Authorization'] = 'Bearer $token';
        if (code != null) {
          request.headers['Content-Type'] = 'application/json';
          request.body = jsonEncode({'code': code});
        }
        final response = await _client.send(request);
        if (response.statusCode != 200 &&
            (code == null || response.statusCode != 422)) {
          await response.stream.drain<void>();
          return unavailable;
        }
        final bytes = <int>[];
        await for (final chunk in response.stream) {
          if (bytes.length + chunk.length > 8192) return unavailable;
          bytes.addAll(chunk);
        }
        final json = jsonDecode(utf8.decode(bytes));
        if (json is! Map<String, dynamic>) return unavailable;
        final check = SubscriptionCheck.fromJson(json);
        if (response.statusCode == 422 &&
            check.status != SubscriptionStatus.invalidCode) {
          return unavailable;
        }
        return check;
      })().timeout(const Duration(seconds: 8));
    } on Exception {
      return unavailable;
    }
  }

  void close() => _client.close();
}
