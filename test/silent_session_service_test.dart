import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/auth_service.dart';
import 'package:fasel_plus/services/silent_session_service.dart';

class _FakeAuthService extends AuthService {
  bool validSession;
  final List<bool> loginResults;
  final List<UserProfile> profiles;
  bool selectionResult;
  bool profilesTemporarilyUnavailable;
  int loginCalls = 0;
  int profileCalls = 0;
  int sessionCalls = 0;
  int selectionCalls = 0;
  UserProfile? _profile;

  _FakeAuthService({
    this.validSession = false,
    this.loginResults = const [true],
    this.profiles = const [],
    this.selectionResult = true,
    this.profilesTemporarilyUnavailable = false,
  });

  @override
  UserProfile? get currentProfile => _profile;

  @override
  bool get lastProfilesFetchHadSelectableProfiles => profiles.isNotEmpty;

  @override
  bool get lastProfilesFetchHadTransientFailure =>
      profilesTemporarilyUnavailable;

  @override
  void setCurrentProfile(UserProfile? profile) => _profile = profile;

  @override
  Future<bool> hasValidSession() async {
    sessionCalls++;
    return validSession;
  }

  @override
  Future<bool> login(String email, String password) async {
    final index = loginCalls++;
    if (index >= loginResults.length) return false;
    return loginResults[index];
  }

  @override
  Future<List<UserProfile>> fetchProfiles() async {
    profileCalls++;
    return profiles;
  }

  @override
  Future<bool> selectProfile(String uuid) async {
    selectionCalls++;
    return selectionResult;
  }

  @override
  Future<bool> logout() async => true;
}

UserProfile _profile(String uuid, String name) =>
    UserProfile(uuid: uuid, name: name, avatarUrl: '');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'waits for transport profile selection before reporting ready',
    () async {
      final auth = _FakeAuthService(
        validSession: true,
        profiles: [_profile('transport-badr', 'Badr')],
      );
      final bridge = SilentSessionService.forTesting(auth);

      expect(await bridge.run(), isTrue);
      expect(bridge.isReady, isTrue);
      expect(auth.profileCalls, 1);
      expect(auth.selectionCalls, 1);
      expect(bridge.transportProfile?.uuid, 'transport-badr');
      expect(bridge.transportProfile?.uuid, isNot('local-viewer'));
    },
  );

  test(
    'retries failed transport login within the bounded attempt count',
    () async {
      final auth = _FakeAuthService(
        loginResults: [false, false, true],
        profiles: [_profile('transport-badr', 'Badr')],
      );
      final bridge = SilentSessionService.forTesting(auth);

      expect(await bridge.run(maxAttempts: 3), isTrue);
      expect(auth.loginCalls, 3);
      expect(bridge.isReady, isTrue);
    },
  );

  test(
    'returns failure after bounded attempts when login keeps failing',
    () async {
      final auth = _FakeAuthService(loginResults: [false, false, false]);
      final bridge = SilentSessionService.forTesting(auth);

      expect(await bridge.run(maxAttempts: 99), isFalse);
      expect(auth.loginCalls, 3, reason: 'attempts are capped');
      expect(bridge.isReady, isFalse);
    },
  );

  test('profile selection failure is not reported as readiness', () async {
    final auth = _FakeAuthService(
      validSession: true,
      profiles: [_profile('transport-badr', 'Badr')],
      selectionResult: false,
    );
    final bridge = SilentSessionService.forTesting(auth);

    expect(await bridge.run(maxAttempts: 1), isFalse);
    expect(bridge.isReady, isFalse);
    expect(bridge.transportProfile, isNull);
  });

  test(
    'a missing configured profile cannot use an unrelated cached profile',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('transport_profile_uuid', 'other-profile');
      final auth = _FakeAuthService(
        validSession: true,
        profiles: [_profile('other-profile', 'Someone else')],
      );
      final bridge = SilentSessionService.forTesting(auth);

      expect(await bridge.run(maxAttempts: 3), isFalse);
      expect(bridge.isReady, isFalse);
      expect(auth.profileCalls, 1, reason: 'a confirmed miss is not transient');
      expect(auth.selectionCalls, 0);
    },
  );

  test(
    '502 profile outage preserves selection and suppresses duplicate runs',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('transport_profile_uuid', 'existing-badr-profile');
      final auth = _FakeAuthService(
        validSession: true,
        profilesTemporarilyUnavailable: true,
      );
      final selected = _profile('existing-badr-profile', 'Badr');
      auth.setCurrentProfile(selected);
      final bridge = SilentSessionService.forTesting(auth);

      expect(await bridge.run(maxAttempts: 3), isFalse);
      expect(auth.sessionCalls, 1);
      expect(auth.profileCalls, 1);
      expect(bridge.transportProfile, same(selected));
      expect(prefs.getString('transport_profile_uuid'), selected.uuid);

      // Home may immediately ask for the bridge again after splash; the short
      // outage backoff must not issue another profile/session request burst.
      expect(await bridge.run(maxAttempts: 3), isFalse);
      expect(auth.sessionCalls, 1);
      expect(auth.profileCalls, 1);
      expect(bridge.transportProfile, same(selected));
    },
  );

  test('concurrent callers share one bridge initialization', () async {
    final auth = _FakeAuthService(
      validSession: true,
      profiles: [_profile('transport-badr', 'Badr')],
    );
    final bridge = SilentSessionService.forTesting(auth);

    final results = await Future.wait([bridge.run(), bridge.run()]);

    expect(results, [true, true]);
    expect(auth.profileCalls, 1);
    expect(auth.selectionCalls, 1);
  });
}
