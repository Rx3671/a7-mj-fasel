import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:fasel_plus/core/utils/app_logger.dart';
import 'package:fasel_plus/services/base_service.dart';

/// Outcome of one signup API call.
class SignupApiResult {
  const SignupApiResult({
    required this.ok,
    this.message,
    this.data = const <String, dynamic>{},
  });

  final bool ok;
  final String? message;
  final Map<String, dynamic> data;

  String? get token => data['token']?.toString();
  String? get verifyToken => data['verify_token']?.toString();

  factory SignupApiResult.failure(String? message) =>
      SignupApiResult(ok: false, message: message);
}

/// Native port of the signup wizard served at `faselplus.ac/signup`.
///
/// The website flow was reverse-engineered from its deobfuscated `app.js`:
///
/// 1. `POST /api/signup_otp_request` `{email}` → `{status:"ok", data:{token}}`
/// 2. `POST /api/signup_otp_confirm` `{token, passcode}`
///    → `{status:"ok", data:{verify_token}}`
/// 3. `POST /api/register` with the serialized wizard form, including
///    `otp_token`, `otp_verify_token`, `license`, `confirmSubscribe` and the
///    mandatory `g-recaptcha-response` (server answers `400 Bad request` when
///    the captcha field is missing, so a real reCAPTCHA token is required).
class SignupService extends BaseService {
  static final SignupService _instance = SignupService._internal();
  factory SignupService() => _instance;
  SignupService._internal();

  static const Map<String, String> _headers = {
    'X-Requested-With': 'XMLHttpRequest',
    'Accept': 'application/json, text/javascript, */*; q=0.01',
  };

  /// Step 2a — emails a 6-digit verification code.
  Future<SignupApiResult> requestOtp(String email) =>
      _post('/api/signup_otp_request', {'email': email.trim()});

  /// Step 2b — exchanges the emailed code for a `verify_token`.
  Future<SignupApiResult> confirmOtp({
    required String token,
    required String passcode,
  }) => _post('/api/signup_otp_confirm', {
    'token': token,
    'passcode': passcode.trim(),
  });

  /// Step 3 — creates the account. [recaptchaToken] must come from a real
  /// reCAPTCHA solve (see `SignUpPage`), the server rejects the request
  /// without it.
  Future<SignupApiResult> register({
    required String firstName,
    required String lastName,
    required String phone,
    required String email,
    required String password,
    required String pin,
    required String otpToken,
    required String otpVerifyToken,
    required String license,
    required bool confirmSubscribe,
    required String recaptchaToken,
  }) => _post('/api/register', {
    'firstname': firstName.trim(),
    'lastname': lastName.trim(),
    'phone': phone.trim(),
    'email': email.trim(),
    'password': password,
    'pin': pin.trim(),
    'otp_token': otpToken,
    'otp_verify_token': otpVerifyToken,
    'license': license.trim(),
    if (confirmSubscribe) 'confirmSubscribe': 'yes',
    'g-recaptcha-response': recaptchaToken,
  });

  Future<SignupApiResult> _post(
    String path,
    Map<String, String> data,
  ) async {
    try {
      final response = await dio.post(
        path,
        data: data,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: _headers,
          responseType: ResponseType.plain,
        ),
      );

      final body = response.data?.toString() ?? '';
      final status = response.statusCode ?? 0;
      final decoded = _decode(body);

      if (status >= 200 && status < 300) {
        final payload = decoded?['data'];
        // The site treats a 2xx with no JSON body as success (the register
        // handler only switches to its "done" panel), while OTP endpoints
        // answer with an explicit `status` field.
        final explicitStatus = decoded?['status']?.toString();
        final ok =
            explicitStatus == 'ok' ||
            explicitStatus == null ||
            decoded?['response'] == 'success';
        return SignupApiResult(
          ok: ok,
          message: ok ? null : _messageOf(decoded),
          data: payload is Map
              ? Map<String, dynamic>.from(payload)
              : const <String, dynamic>{},
        );
      }

      AppLogger.warning('Signup', 'HTTP $status for $path');
      return SignupApiResult.failure(_messageOf(decoded));
    } catch (error, stack) {
      AppLogger.error('Signup', 'Request failed for $path', error, stack);
      return SignupApiResult.failure('تعذر الاتصال بالخادم، حاول مرة أخرى');
    }
  }

  Map<String, dynamic>? _decode(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  String? _messageOf(Map<String, dynamic>? decoded) {
    if (decoded == null) return null;
    final data = decoded['data'];
    final nested = data is Map ? data['message']?.toString() : null;
    if (nested != null && nested.isNotEmpty) return nested;
    final direct = decoded['response']?.toString();
    if (direct != null && direct.isNotEmpty && direct != 'failure') {
      return direct;
    }
    return null;
  }
}
