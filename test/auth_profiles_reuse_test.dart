import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/auth_service.dart';
import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/services/network_client.dart';
import 'package:fasel_plus/services/silent_session_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _profileHtml =
    '<html><a class="profile-item" '
    'href="/api/select-profile/profile-1"><h3>Viewer</h3></a></html>';
const _otherProfileHtml =
    '<html><a class="profile-item" '
    'href="/api/select-profile/profile-2"><h3>Other viewer</h3></a></html>';

// Reduced fixture from the captured /profiles DOM. It preserves the selectors
// and selectable UUID shape used by the real profile page without depending on
// the large, unrelated evidence bundle in a test checkout.
const _badrProfileHtml = '''
<html><div class="usr-det-box-item">
  <div class="usr-det-box-item-card" data-uuid="83838e5a-ac6e-e765-e3b8-2736cfae7f52"
       data-avatar="/wp-content/themes/Faselplus/Assets/imgs/avatars/29.png">
    <div class="usr-nm"><h3> Badr</h3></div>
  </div>
</div></html>
''';

class _ProfilesAdapter implements HttpClientAdapter {
  final requests = <String>[];
  final responseTypes = <String, ResponseType>{};
  String profilesHtml = _profileHtml;
  String settingsHtml = '<html></html>';
  String? profilesContentType;
  int profilesStatusCode = 200;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add('${options.method} ${options.path}');
    responseTypes[options.path] = options.responseType;
    if (options.path == '/profiles') {
      return ResponseBody.fromString(
        profilesHtml,
        profilesStatusCode,
        headers: profilesContentType == null
            ? null
            : {
                Headers.contentTypeHeader: [profilesContentType!],
              },
      );
    }
    if (options.path == '/settings') {
      return ResponseBody.fromString(settingsHtml, 200);
    }
    if (options.path == '/api/login') {
      return ResponseBody.fromString('{"response":"success"}', 200);
    }
    throw StateError('Unexpected request: ${options.path}');
  }

  @override
  void close({bool force = false}) {}

  int get profileGets => requests.where((r) => r == 'GET /profiles').length;
}

class _FailingFastClient implements NetworkClient {
  int profileGets = 0;

  @override
  Future<FastResponse> get(
    String path, {
    Map<String, String>? headers,
    String? referer,
    CookieJar? cookieJar,
    bool isFullUrl = false,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (path == '/profiles') profileGets++;
    return FastResponse(
      statusCode: 502,
      data: '',
      requestTimeMs: 0,
      url: path,
      error: 'HTTP 502',
    );
  }

  @override
  Future<FastResponse> post(
    String path, {
    dynamic data,
    Map<String, String>? headers,
    String? referer,
    CookieJar? cookieJar,
    bool isFullUrl = false,
    Duration timeout = const Duration(seconds: 20),
  }) => get(
    path,
    headers: headers,
    referer: referer,
    cookieJar: cookieJar,
    isFullUrl: isFullUrl,
    timeout: timeout,
  );
}

class _TestAuthService extends AuthService {
  _TestAuthService(this._dio, this._jar, {NetworkClient? fastClient})
    : _fastClient = fastClient;

  final Dio _dio;
  final CookieJar _jar;
  final NetworkClient? _fastClient;

  @override
  Dio get dio => _dio;

  @override
  CookieJar get cookieJar => _jar;

  @override
  NetworkClient get fastNet => _fastClient ?? super.fastNet;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _ProfilesAdapter adapter;
  late CookieJar jar;
  late _TestAuthService auth;
  final uri = Uri.parse(BaseService.baseUrl);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    adapter = _ProfilesAdapter();
    jar = CookieJar();
    await jar.saveFromResponse(uri, [Cookie('access-token', 'session-a')]);
    auth = _TestAuthService(
      Dio(BaseOptions(baseUrl: BaseService.baseUrl))
        ..httpClientAdapter = adapter,
      jar,
    );
  });

  test(
    'a verified profiles page is consumed once, without another GET',
    () async {
      expect(await auth.hasValidSession(), isTrue);
      expect(adapter.profileGets, 1);
      expect(adapter.responseTypes['/profiles'], ResponseType.plain);
      expect((await auth.fetchProfiles()).single.uuid, 'profile-1');
      expect(adapter.profileGets, 1);

      adapter.profilesHtml = _otherProfileHtml;
      expect((await auth.fetchProfiles()).single.uuid, 'profile-2');
      expect(adapter.profileGets, 2);
    },
  );

  test('changed session cookie rejects verified HTML', () async {
    expect(await auth.hasValidSession(), isTrue);
    await jar.saveFromResponse(uri, [Cookie('access-token', 'session-b')]);
    adapter.profilesHtml = _otherProfileHtml;
    expect((await auth.fetchProfiles()).single.uuid, 'profile-2');
    expect(adapter.profileGets, 2);
  });

  test(
    'login clears the verified page even if cookie remains unchanged',
    () async {
      expect(await auth.hasValidSession(), isTrue);
      expect(await auth.login('test@example.test', 'password'), isTrue);
      adapter.profilesHtml = _otherProfileHtml;
      expect((await auth.fetchProfiles()).single.uuid, 'profile-2');
      expect(adapter.profileGets, 2);
    },
  );

  test('login response invalidates session and cannot be reused', () async {
    adapter.profilesHtml =
        '<form action="/api/login"><input name="email"></form>';
    expect(await auth.hasValidSession(), isFalse);
    adapter.profilesHtml = _profileHtml;
    expect((await auth.fetchProfiles()).single.uuid, 'profile-1');
    expect(adapter.profileGets, 2);
  });

  test('JSON verification response is never cached as profiles HTML', () async {
    adapter.profilesHtml = '{"profiles":[{"name":"Viewer"}]}';
    adapter.profilesContentType = Headers.jsonContentType;
    expect(await auth.hasValidSession(), isTrue);
    adapter.profilesHtml = _profileHtml;
    adapter.profilesContentType = null;
    expect((await auth.fetchProfiles()).single.uuid, 'profile-1');
    expect(adapter.profileGets, 2);
  });

  test('full HTML without profile markers is not cached', () async {
    adapter.profilesHtml = '<html><body>Loading</body></html>';
    expect(await auth.hasValidSession(), isTrue);
    adapter.profilesHtml = _profileHtml;
    expect((await auth.fetchProfiles()).single.uuid, 'profile-1');
    expect(adapter.profileGets, 2);
  });

  test(
    'logs neither parsed profile identifiers nor raw HTML snippets',
    () async {
      final previous = debugPrint;
      final messages = <String>[];
      debugPrint = (message, {wrapWidth}) {
        if (message != null) messages.add(message);
      };
      try {
        adapter.profilesHtml =
            '<html><a class="profile-item" '
            'href="/api/select-profile/private-uuid">'
            '<h3>Private viewer name</h3></a></html>';
        expect((await auth.fetchProfiles()).single.name, 'Private viewer name');
        adapter.profilesHtml = '<html><body>Private HTML snippet</body></html>';
        adapter.settingsHtml = _profileHtml;
        await auth.fetchProfiles();
        expect(messages.join('\n'), isNot(contains('private-uuid')));
        expect(messages.join('\n'), isNot(contains('Private viewer name')));
        expect(messages.join('\n'), isNot(contains('Private HTML snippet')));
      } finally {
        debugPrint = previous;
      }
    },
  );

  test(
    'captured profile markup finds and selects the configured Badr profile',
    () async {
      adapter.profilesHtml = _badrProfileHtml;
      final bridge = SilentSessionService.forTesting(auth);

      expect(await bridge.run(maxAttempts: 1), isTrue);
      expect(bridge.transportProfile?.name, 'Badr');
      final cookies = await jar.loadForRequest(uri);
      expect(
        cookies.any(
          (cookie) =>
              cookie.name == '_faselplus-profile-id' &&
              cookie.value == '83838e5a-ac6e-e765-e3b8-2736cfae7f52',
        ),
        isTrue,
      );
      expect(adapter.profileGets, 1);
    },
  );

  test('empty verified page retains settings fallback', () async {
    adapter.profilesHtml = '<html><body>No profiles</body></html>';
    adapter.settingsHtml = _otherProfileHtml;
    expect(await auth.hasValidSession(), isTrue);
    expect((await auth.fetchProfiles()).single.uuid, 'profile-2');
    expect(
      adapter.profileGets,
      2,
    ); // No marker: verification HTML is not cached.
    expect(adapter.requests, contains('GET /settings'));
  });

  test('502 keeps the existing Badr profile and cookie state', () async {
    adapter.profilesStatusCode = 502;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('remembered_profile_uuid', 'badr-profile');
    await prefs.setString('transport_profile_uuid', 'badr-profile');
    await jar.saveFromResponse(uri, [
      Cookie('_faselplus-profile-id', 'badr-profile'),
    ]);
    final selected = UserProfile(
      uuid: 'badr-profile',
      name: 'Badr',
      avatarUrl: '',
    );
    final failingFastClient = _FailingFastClient();
    final outageAuth = _TestAuthService(
      Dio(BaseOptions(baseUrl: BaseService.baseUrl))
        ..httpClientAdapter = adapter,
      jar,
      fastClient: failingFastClient,
    )..setCurrentProfile(selected);

    expect(await outageAuth.fetchProfiles(), isEmpty);
    expect(outageAuth.lastProfilesFetchHadTransientFailure, isTrue);
    expect(outageAuth.currentProfile, same(selected));
    expect(adapter.profileGets, 1);
    expect(failingFastClient.profileGets, 1);
    expect(prefs.getString('remembered_profile_uuid'), 'badr-profile');
    expect(prefs.getString('transport_profile_uuid'), 'badr-profile');
    final cookies = await jar.loadForRequest(uri);
    expect(
      cookies.any(
        (cookie) =>
            cookie.name == 'access-token' && cookie.value == 'session-a',
      ),
      isTrue,
    );
    expect(
      cookies.any(
        (cookie) =>
            cookie.name == '_faselplus-profile-id' &&
            cookie.value == 'badr-profile',
      ),
      isTrue,
    );
  });
}
