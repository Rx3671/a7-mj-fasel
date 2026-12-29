import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as parser;
import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Handles authentication and profile management.
class AuthService extends BaseService {
  // Only the next fetchProfiles() may consume a successful verification page.
  // Keep this on the service instance, not in a process-wide/network cache.
  String? _verifiedProfilesHtml;
  String? _verifiedSessionSignature;
  DateTime? _verifiedAt;
  int _verificationGeneration = 0;
  bool _lastProfilesFetchHadSelectableProfiles = false;
  bool get lastProfilesFetchHadSelectableProfiles =>
      _lastProfilesFetchHadSelectableProfiles;
  bool _lastProfilesFetchHadTransientFailure = false;
  bool get lastProfilesFetchHadTransientFailure =>
      _lastProfilesFetchHadTransientFailure;
  static const _verifiedProfilesLifetime = Duration(seconds: 10);

  void _clearVerifiedProfiles() {
    _verificationGeneration++;
    _verifiedProfilesHtml = null;
    _verifiedSessionSignature = null;
    _verifiedAt = null;
  }

  // Include both session and selected-profile cookies so an account/profile
  // change cannot reuse a previous session's page. Never print this value.
  String _sessionSignature(List<Cookie> cookies) {
    final relevant =
        cookies
            .where((cookie) {
              final name = cookie.name.toLowerCase();
              return name.contains('access-token') ||
                  name.contains('remember_web') ||
                  name.contains('session') ||
                  name.contains('profile-id');
            })
            .map((cookie) => '${cookie.name}=${cookie.value}')
            .toList()
          ..sort();
    return relevant.join('\u0000');
  }

  Future<String?> _takeVerifiedProfiles() async {
    final html = _verifiedProfilesHtml;
    final signature = _verifiedSessionSignature;
    final verifiedAt = _verifiedAt;
    _clearVerifiedProfiles(); // Single-use, including on an expired/mismatched hit.
    final generation = _verificationGeneration;
    if (html == null ||
        signature == null ||
        verifiedAt == null ||
        DateTime.now().difference(verifiedAt) >= _verifiedProfilesLifetime) {
      return null;
    }
    try {
      final cookies = await cookieJar.loadForRequest(
        Uri.parse(BaseService.baseUrl),
      );
      return _verificationGeneration == generation &&
              _sessionSignature(cookies) == signature
          ? html
          : null;
    } catch (_) {
      return null; // Preserve the ordinary network/fallback path.
    }
  }

  UserProfile? _currentProfile;
  UserProfile? get currentProfile => _currentProfile;

  void setCurrentProfile(UserProfile? profile) {
    _currentProfile = profile;
  }

  /// Login with email and password using High-Performance Client.
  Future<bool> login(String email, String password) async {
    _clearVerifiedProfiles();
    try {
      final response = await dio.post(
        '/api/login',
        data: {'email': email, 'password': password},
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.plain,
          headers: {
            'Accept': 'application/json, text/javascript, */*; q=0.01',
            'X-Requested-With': 'XMLHttpRequest',
            'Referer': '${BaseService.baseUrl}/login',
          },
        ),
      );

      debugPrint('Login Status: ${response.statusCode}');

      if (_isLoginSuccess(response.data)) {
        return await _hasSessionCookie();
      }

      if (await _hasSessionCookie()) {
        return true;
      }
    } catch (e) {
      debugPrint('Dio Login Error, trying fast client fallback: $e');
    }

    final response = await fastNet.post(
      '/api/login',
      data: {'email': email, 'password': password},
      cookieJar: cookieJar,
      headers: {
        'Accept': 'application/json, text/javascript, */*; q=0.01',
        'X-Requested-With': 'XMLHttpRequest',
      },
      referer: '${BaseService.baseUrl}/login',
    );

    debugPrint('Fast Login Status: ${response.statusCode}');

    if (response.isSuccess && _isLoginSuccess(response.data)) {
      return await _hasSessionCookie();
    }

    return _hasSessionCookie();
  }

  bool _isLoginSuccess(dynamic rawData) {
    final body = rawData?.toString() ?? '';
    if (body.isEmpty) return false;
    return body.contains('"response":"success"') ||
        body.contains('"success":true') ||
        body.contains('"status":200') ||
        body.contains('success');
  }

  Future<bool> _hasSessionCookie() async {
    final cookies = await cookieJar.loadForRequest(
      Uri.parse(BaseService.baseUrl),
    );
    final hasSession = cookies.any(_isSessionCookie);
    debugPrint(
      'Session cookies after auth: ${cookies.map((c) => c.name).join(', ')}',
    );
    return hasSession;
  }

  bool _isSessionCookie(Cookie c) {
    final name = c.name.toLowerCase();
    return name.contains('access-token') ||
        name.contains('remember_web') ||
        name.contains('laravel_session') ||
        name.contains('session');
  }

  bool _looksLikeLoginPage(String html) {
    return html.contains('id="exampleInputEmail1"') ||
        html.contains('action="/api/login"') ||
        html.contains('name="email"') ||
        html.contains('name="password"');
  }

  bool _looksLikeCloudflareChallenge(String html) {
    return html.contains('cf-turnstile') ||
        html.contains('Cloudflare') ||
        html.contains('cf-chl') ||
        html.contains('Just a moment');
  }

  bool _isFullProfilesHtml(String html) {
    if (!RegExp(
      r'<(?:!doctype\s+html|html\b)',
      caseSensitive: false,
    ).hasMatch(html)) {
      return false;
    }
    return html.contains('select-profile/') ||
        html.contains('usr-det-box-item-card') ||
        html.contains('p-user-card') ||
        html.contains('profiles-list') ||
        html.contains('profile-item');
  }

  /// Verifies if the local persistent session is still valid.
  /// Bypasses the login screen completely if true.
  Future<bool> hasValidSession() async {
    _clearVerifiedProfiles();
    final generation = _verificationGeneration;
    // 1. Check local persistent cookies directly
    final cookies = await cookieJar.loadForRequest(
      Uri.parse(BaseService.baseUrl),
    );

    // Check for both session tokens and potential profile IDs
    final hasToken = cookies.any(
      (c) =>
          c.name.contains('access-token') ||
          c.name.contains('profile-id') ||
          c.name.contains('remember_web'),
    );

    debugPrint('Session Check: Found cookies? $hasToken');

    if (!hasToken) {
      return false;
    }

    // 2. Fast lightweight network verification
    try {
      final response = await dio.get(
        '/profiles',
        options: BaseService.htmlPageOptions(
          referer: '${BaseService.baseUrl}/login',
        ),
      );

      if (response.statusCode == 200) {
        final html = response.data.toString();
        // If the server forced a redirect to login form, the session expired
        if (_looksLikeLoginPage(html)) {
          debugPrint('Session invalidated by server response');
          cookieJar.deleteAll();
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.remove('remembered_profile_uuid');
          } catch (_) {}
          return false;
        }
        if (response.data is String &&
            _isFullProfilesHtml(html) &&
            !_looksLikeCloudflareChallenge(html)) {
          // Never retain a page if cookies changed during verification, even
          // when a redirect/refresh returned a superficially valid HTML page.
          final currentCookies = await cookieJar.loadForRequest(
            Uri.parse(BaseService.baseUrl),
          );
          if (_verificationGeneration == generation &&
              _sessionSignature(currentCookies) == _sessionSignature(cookies)) {
            _verifiedProfilesHtml = html;
            _verifiedSessionSignature = _sessionSignature(currentCookies);
            _verifiedAt = DateTime.now();
          }
        }
        return true;
      }
    } on DioException catch (e) {
      debugPrint('Session verification network error: ${e.type}');
      // If we got a network disconnected error, DO NOT log the user out!
      if (e.type != DioExceptionType.badResponse) {
        return true;
      }
    } catch (e) {
      debugPrint('Session verification unexpected error: $e');
    }

    return true;
  }

  /// Logout and clear cookies.
  Future<bool> logout() async {
    _clearVerifiedProfiles();
    final response = await fastNet.get(
      '/api/logout',
      cookieJar: cookieJar,
      headers: {'X-Requested-With': 'XMLHttpRequest'},
    );

    cookieJar.deleteAll();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('remembered_profile_uuid');
    } catch (_) {}
    return response.isSuccess;
  }

  /// Update user profile.
  Future<bool> updateProfile({
    required String uuid,
    required String name,
    required String avatarPath,
    String restrictions = 'default',
    bool autoplay = true,
  }) async {
    try {
      final response = await dio.post(
        '/api/edit-profile',
        data: {
          'uuid': uuid,
          'name': name,
          'avatar': avatarPath,
          'restrictions': restrictions,
          'autoplay': autoplay ? 'on' : 'off',
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: {
            'X-Requested-With': 'XMLHttpRequest',
            'Accept': '*/*',
            'Sec-Fetch-Site': 'same-origin',
            'Sec-Fetch-Mode': 'cors',
            'Sec-Fetch-Dest': 'empty',
          },
        ),
      );

      debugPrint('Update Profile Status: ${response.statusCode}');

      final data = response.data;
      if (data is Map) {
        if (data['response'] == 'success' && data['status'] == 200) {
          return true;
        }
      }
      return false;
    } catch (e) {
      debugPrint('Update Profile Error: $e');
      return false;
    }
  }

  /// Fetch complete account settings bundle (info, profiles, devices, membership)
  Future<AccountSettingsBundle?> fetchAccountSettingsBundle() async {
    try {
      final response = await dio.get(
        '/settings',
        options: Options(
          responseType: ResponseType.plain,
          headers: {
            'X-Requested-With': null,
            'Accept':
                'text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8',
          },
        ),
      );
      if (response.statusCode == 200) {
        final document = parser.parse(response.data.toString());

        // 1. Parse Account Info
        final form = document.querySelector('form.user-info-form');
        UserAccountInfo? accountInfo;
        if (form != null) {
          accountInfo = UserAccountInfo(
            firstName:
                form
                    .querySelector('input[name="firstname"]')
                    ?.attributes['value'] ??
                '',
            lastName:
                form
                    .querySelector('input[name="lastname"]')
                    ?.attributes['value'] ??
                '',
            email:
                form
                    .querySelector('input#emailAddressInput')
                    ?.attributes['value'] ??
                '',
            phone:
                form
                    .querySelector('input[name="phone"]')
                    ?.attributes['value'] ??
                '',
            pin:
                form.querySelector('input[name="pin"]')?.attributes['value'] ??
                '',
          );
        }
        if (accountInfo == null) return null;

        // 2. Parse Profiles
        List<AccountUserProfile> profiles = [];
        final profileCards = document.querySelectorAll(
          '.p-user-card:not(.p-devices-card)',
        );
        for (var card in profileCards) {
          // Exclude "add profile" link if present
          if (card.querySelector('.fa-plus') != null ||
              card.text.contains('إضافة')) {
            continue;
          }

          final name =
              card
                  .querySelector('.p-usr-name h3, h4, strong, .name')
                  ?.text
                  .trim() ??
              '';
          final subtitle = card
              .querySelector('.p-usr-name h5, p, span.subtitle')
              ?.text
              .trim();
          String avatarUrl = '';
          final img = card.querySelector('.p-usr-img img, img');
          if (img != null) {
            avatarUrl = img.attributes['src'] ?? '';
            if (avatarUrl.startsWith('//')) {
              avatarUrl = 'https:$avatarUrl';
            } else if (avatarUrl.startsWith('/') &&
                !avatarUrl.startsWith('//')) {
              avatarUrl = '${BaseService.baseUrl}$avatarUrl';
            }
          }
          final editUrl =
              card.attributes['href'] ??
              card.querySelector('a')?.attributes['href'];
          final isPrimary =
              subtitle?.contains('الأساسي') == true ||
              card.text.contains('الأساسي');

          if (name.isNotEmpty) {
            profiles.add(
              AccountUserProfile(
                name: name,
                subtitle: subtitle,
                avatarUrl: avatarUrl,
                editUrl: editUrl,
                isPrimary: isPrimary,
              ),
            );
          }
        }

        // 3. Parse Devices
        List<AccountDevice> devices = [];
        final deviceCards = document.querySelectorAll(
          '.p-user-card.p-devices-card',
        );
        for (var card in deviceCards) {
          final name =
              card
                  .querySelector('.p-usr-name h3, h4, strong, .device-name')
                  ?.text
                  .trim() ??
              '';
          String iconUrl = '';
          final img = card.querySelector('.p-usr-img img, img');
          if (img != null) {
            iconUrl = img.attributes['src'] ?? '';
            if (iconUrl.startsWith('//')) {
              iconUrl = 'https:$iconUrl';
            } else if (iconUrl.startsWith('/') && !iconUrl.startsWith('//')) {
              iconUrl = '${BaseService.baseUrl}$iconUrl';
            }
          }

          final metaP = card.querySelectorAll('.p-usr-name h5, p');
          String metadata = metaP
              .map((e) => e.text.trim())
              .where((t) => t.isNotEmpty)
              .join(' • ');

          final deleteBtn = card.querySelector(
            'button.delete-device, a.delete-device',
          );
          final id = deleteBtn?.attributes['data-device'] ?? '';
          bool canDelete = id.isNotEmpty;

          String? cooldownNotice;
          if (!canDelete) {
            final noticeEl = card.querySelector(
              '.p-ds-btn, .text-danger, small, p.notice',
            );
            if (noticeEl != null) cooldownNotice = noticeEl.text.trim();
          }

          bool isCurrent =
              card.text.contains('الحالي') ||
              metadata.contains('الحالي') ||
              (cooldownNotice?.contains('الحالي') ?? false);

          if (name.isNotEmpty || metadata.isNotEmpty) {
            devices.add(
              AccountDevice(
                id: id,
                name: name,
                iconUrl: iconUrl,
                metadata: metadata,
                isCurrent: isCurrent,
                canDelete: canDelete,
                cooldownNotice: cooldownNotice,
              ),
            );
          }
        }

        // 4. Parse Membership
        AccountMembership? membership;
        final membCardTxt =
            document.querySelector('.prf-memb-card-item-txt') ??
            document.querySelector('.prf-memb-card-item');
        if (membCardTxt != null) {
          String planTitle =
              membCardTxt.querySelector('h6, h4, strong')?.text.trim() ??
              'عضوية';

          String status = '';
          String duration = '';
          final h5 = membCardTxt.querySelector('h5');
          if (h5 != null) {
            final h5Text = h5.text.trim(); // "صالحة  / لمدة 30 يوم"
            if (h5Text.contains('/')) {
              final parts = h5Text.split('/');
              status = parts[0].trim();
              duration = parts.sublist(1).join('/').trim();
            } else {
              status = h5Text;
              // Check if span is nested
              final span = h5.querySelector('span');
              if (span != null) {
                duration = span.text.trim();
                // Remove duration text from status if nested
                status = status.replaceFirst(duration, '').trim();
              }
            }
          }

          String expiryText = '';
          final timeDiv = membCardTxt.querySelector('.memb-crd-time p');
          if (timeDiv != null) {
            expiryText = timeDiv.text.trim(); // "الانتهاء: 2026-04-01"
          }

          // Fallback parsing for legacy DOM
          if (status.isEmpty && expiryText.isEmpty) {
            final texts = membCardTxt
                .querySelectorAll('li, p, span')
                .map((e) => e.text.trim())
                .toList();
            for (var t in texts) {
              if (t.contains('خطة')) {
                planTitle = t;
              } else if (t.contains('صالحة') || t.contains('نشط')) {
                status = t;
              } else if (t.contains('لمدة')) {
                duration = t;
              } else if (t.contains('الانتهاء') ||
                  RegExp(r'\d{4}-\d{2}-\d{2}').hasMatch(t)) {
                expiryText = t;
              }
            }
          }

          // Cleanup slash prefix in duration
          if (duration.startsWith('/')) {
            duration = duration.substring(1).trim();
          }

          membership = AccountMembership(
            planTitle: planTitle,
            status: status,
            duration: duration,
            expiryText: expiryText,
          );
        }

        return AccountSettingsBundle(
          accountInfo: accountInfo,
          profiles: profiles,
          devices: devices,
          membership: membership,
        );
      }
    } catch (e) {
      debugPrint('Fetch Account Settings Error: $e');
    }
    return null;
  }

  Future<bool> updateAccountInfo({
    required String firstName,
    required String lastName,
    required String phone,
    required String pin,
  }) async {
    try {
      final response = await dio.post(
        '/api/user',
        data: {
          'firstname': firstName,
          'lastname': lastName,
          'phone': phone,
          'pin': pin,
        },
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
      final data = response.data;
      if (data is Map &&
          data['response'] == 'success' &&
          data['status'] == 200) {
        return true;
      }
    } catch (e) {
      debugPrint('Update Account Error: $e');
    }
    return false;
  }

  Future<bool> resetPassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    try {
      final response = await dio.post(
        '/api/reset-password',
        data: {
          'current-password': currentPassword,
          'new-password': newPassword,
        },
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
      final data = response.data;
      if (data is Map &&
          data['response'] == 'success' &&
          data['status'] == 200) {
        return true;
      }
    } catch (e) {
      debugPrint('Reset Password Error: $e');
    }
    return false;
  }

  bool _isTransientProfilesFailure(DioException error) {
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.connectionError) {
      return true;
    }
    final statusCode = error.response?.statusCode;
    return statusCode != null && statusCode >= 500;
  }

  /// Fetch all profiles for the current user.
  Future<List<UserProfile>> fetchProfiles() async {
    _lastProfilesFetchHadSelectableProfiles = false;
    _lastProfilesFetchHadTransientFailure = false;
    final verifiedHtml = await _takeVerifiedProfiles();
    try {
      // Reuse only the immediately verified page; otherwise keep the normal
      // Dio -> settings -> fast client fallback behavior unchanged.
      final response = verifiedHtml == null
          ? await dio.get(
              '/profiles',
              options: BaseService.htmlPageOptions(
                referer: '${BaseService.baseUrl}/login',
              ),
            )
          : null;

      if (verifiedHtml != null || response?.statusCode == 200) {
        final html = verifiedHtml ?? response!.data.toString();
        debugPrint('Profiles Page Load Success. Body length: ${html.length}');

        if (_looksLikeLoginPage(html)) {
          debugPrint(
            'Profiles request returned login page; session cookie was not accepted.',
          );
        } else if (_looksLikeCloudflareChallenge(html)) {
          debugPrint('Profiles request returned Cloudflare/bot protection.');
        } else {
          final profiles = _parseProfiles(html);
          if (profiles.isNotEmpty) {
            _lastProfilesFetchHadSelectableProfiles = true;
            return profiles;
          }
        }

        // Step 2: Fallback - try settings page if profiles page was empty.
        debugPrint('Profiles page returned empty, trying settings fallback...');
        final settingsResponse = await dio.get(
          '/settings',
          options: BaseService.htmlPageOptions(
            referer: '${BaseService.baseUrl}/profiles',
          ),
        );

        if (settingsResponse.statusCode == 200) {
          final settingsHtml = settingsResponse.data.toString();
          final profiles = _parseProfiles(settingsHtml);
          if (profiles.isNotEmpty) {
            _lastProfilesFetchHadSelectableProfiles = true;
            return profiles;
          }
        }
      }
    } on DioException catch (e) {
      _lastProfilesFetchHadTransientFailure = _isTransientProfilesFailure(e);
      debugPrint('Dio Fetch Profiles Error, trying fast client fallback: $e');
    } catch (e) {
      debugPrint('Dio Fetch Profiles Error, trying fast client fallback: $e');
    }

    try {
      final response = await fastNet.get(
        '/profiles',
        cookieJar: cookieJar,
        referer: '${BaseService.baseUrl}/login',
      );
      _lastProfilesFetchHadTransientFailure =
          !response.isSuccess && response.statusCode >= 500;

      if (response.isSuccess) {
        if (_looksLikeLoginPage(response.data)) {
          debugPrint('Fast profiles request returned login page.');
          return [];
        }
        if (_looksLikeCloudflareChallenge(response.data)) {
          debugPrint(
            'Fast profiles request returned Cloudflare/bot protection.',
          );
          return [];
        }
        final profiles = _parseProfiles(response.data);
        if (profiles.isNotEmpty) {
          _lastProfilesFetchHadSelectableProfiles = true;
          return profiles;
        }
      }
    } catch (e) {
      debugPrint('Fast Fetch Profiles Error: $e');
    }

    return [];
  }

  List<UserProfile> _parseProfiles(String htmlBody) {
    if (htmlBody.contains('cf-turnstile') || htmlBody.contains('Cloudflare')) {
      debugPrint(
        '⚠️ SECURITY ALERT: Cloudflare/Bot protection detected in profiles page',
      );
    }

    final document = parser.parse(htmlBody);

    // Expanded selectors to find profile cards in various site versions
    final cards = document.querySelectorAll(
      '.usr-det-box-item-card, '
      '.p-user-card, '
      'a[href*="/api/select-profile/"], '
      '.usr-det-box, '
      '.profiles-list .profile, '
      '.profile-item',
    );

    debugPrint('Parsing Profiles: Found ${cards.length} potential cards');

    if (cards.isEmpty && !htmlBody.contains('Cloudflare')) {
      debugPrint('No profile cards found in profiles response');
    }

    List<UserProfile> profiles = [];

    for (var card in cards) {
      // 1. Try to get UUID from data-uuid or href
      String? uuid = card.attributes['data-uuid'];
      if (uuid == null) {
        final href =
            card.attributes['href'] ??
            card.querySelector('a')?.attributes['href'];
        if (href != null && href.contains('select-profile/')) {
          final parts = href.split('/');
          uuid = parts.lastWhere((p) => p.isNotEmpty, orElse: () => '');
        }
      }

      if (uuid == null || uuid.isEmpty) {
        // Try looking for uuid in nested elements
        final link = card.querySelector('a[href*="select-profile"]');
        if (link != null) {
          final href = link.attributes['href'] ?? '';
          uuid = href
              .split('/')
              .lastWhere((p) => p.isNotEmpty, orElse: () => '');
        }
      }

      if (uuid == null || uuid.isEmpty) continue;

      // 2. Try to get Avatar
      String? relativeAvatar = card.attributes['data-avatar'];
      if (relativeAvatar == null) {
        final img = card.querySelector('img');
        relativeAvatar = img?.attributes['src'] ?? img?.attributes['data-src'];
      }

      String avatar = '';
      if (relativeAvatar != null) {
        if (relativeAvatar.startsWith('http')) {
          avatar = relativeAvatar;
        } else {
          final cleanPath = relativeAvatar.startsWith('/')
              ? relativeAvatar
              : '/$relativeAvatar';
          avatar = '${BaseService.baseUrl}$cleanPath';
        }
      }

      // 3. Try to get Name
      String name =
          card
              .querySelector(
                '.usr-nm h3, .p-usr-name h3, h3, h4, .name, strong',
              )
              ?.text
              .trim() ??
          '';
      if (name.isEmpty) {
        // Fallback: try to find any text that isn't empty
        name = card.text.trim();
        if (name.length > 30) name = name.substring(0, 30);
      }

      if (name.isEmpty) name = 'User';

      profiles.add(UserProfile(uuid: uuid, name: name, avatarUrl: avatar));
    }

    // Deduplicate profiles by UUID
    final seen = <String>{};
    final uniqueProfiles = profiles.where((p) => seen.add(p.uuid)).toList();
    debugPrint('Total unique profiles parsed: ${uniqueProfiles.length}');
    return uniqueProfiles;
  }

  /// Select a profile by UUID.
  Future<bool> selectProfile(String uuid) async {
    _clearVerifiedProfiles();
    try {
      // Get the domain from the current base URL dynamically
      final baseUri = Uri.parse(BaseService.baseUrl);
      final hostParts = baseUri.host.split('.');
      final domain = hostParts.length >= 2
          ? '.${hostParts.skip(hostParts.length - 2).join('.')}'
          : baseUri.host;

      final cookie = Cookie('_faselplus-profile-id', uuid)
        ..domain = domain
        ..path = '/'
        ..httpOnly = false
        ..maxAge = 31536000; // 1 year

      await cookieJar.saveFromResponse(baseUri, [cookie]);

      final check = await cookieJar.loadForRequest(baseUri);
      final inJar = check.any((c) => c.name == '_faselplus-profile-id');
      debugPrint('Profile cookie ${inJar ? 'stored' : 'MISSING'}');

      // Save profile uuid to SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('remembered_profile_uuid', uuid);

      _currentProfile = null; // Clear to force refresh if needed
      return true;
    } catch (e) {
      debugPrint('Select Profile Error: $e');
      return false;
    }
  }
}
