import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/core/config/fixed_account.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/local_account_store.dart';
import 'package:fasel_plus/services/local_auth_path.dart';
import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/playback_sync_queue.dart';
import 'package:fasel_plus/services/resume_store.dart';
import 'package:fasel_plus/services/watchlist_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final realCloud = CloudAccount.instance;
  setUp(() async {
    CloudAccount.instance = _FakeCloudAccount();
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    AccountDataScope.resetForTest();
    PlaybackSyncQueue.resetForTest();
    await LocalAccountStore.remove();
  });
  tearDown(() => CloudAccount.instance = realCloud);

  group('account file', () {
    test('names the transport profile independently of the local account', () {
      expect(FixedAccount.profileName, 'Badr');
    });
  });

  group('suggested profile name', () {
    test('derives a name from the e-mail local part', () {
      expect(LocalAccountStore.suggestedName('badr@x.com'), 'badr');
      expect(
        LocalAccountStore.suggestedName('abdul.majeed@x.com'),
        'abdul majeed',
      );
      expect(LocalAccountStore.suggestedName('a_b-c@x.com'), 'a b c');
    });
  });

  group('local registration', () {
    test('rejects a bad e-mail, short password and short name', () async {
      expect(await localAccSignUp(email: 'nope'), isNotNull);
      expect(
        await localAccSignUp(email: 'a@b.com', password: '123', name: 'ok'),
        isNotNull,
      );
      expect(
        await localAccSignUp(email: 'a@b.com', password: 'secret12', name: 'x'),
        isNotNull,
      );
    });

    test('creates the account and opens the session', () async {
      expect(
        await localAccSignUp(
          email: 'a@b.com',
          password: 'secret12',
          name: 'Badr',
        ),
        isNull,
      );
      final acc = await LocalAccountStore.current();
      expect(acc?.email, 'a@b.com');
      expect(acc?.name, 'Badr');
      expect(await LocalAuthPath.canEnter(), isTrue);
    });

    test('keeps the typed profile name separate from the e-mail', () async {
      await localAccSignUp(
        email: 'someone@x.com',
        password: 'secret12',
        name: 'بروفايلي',
      );
      final acc = await LocalAccountStore.current();
      expect(acc?.name, 'بروفايلي');
      expect(acc?.name, isNot(acc?.email));
    });
  });

  group('account data isolation', () {
    test(
      'registration and returning sign-in preserve only that owner data',
      () async {
        await localAccSignUp(email: 'a@b.com', name: 'Viewer A');
        await WatchlistStore.add(contentUrl: '/a', title: 'A film');
        await ResumeStore.save(
          title: 'A film',
          watchUrl: '/watch/a',
          isSeries: false,
          position: const Duration(minutes: 6),
          duration: const Duration(minutes: 90),
        );
        await ResumeStore.markFinished(title: 'A finished', isSeries: false);
        await LocalAuthPath.signOut();
        expect(AccountDataScope.owner, isNull);
        expect(await WatchlistStore.all(), isEmpty);
        expect(await ResumeStore.forSync(), isEmpty);
        expect(await ResumeStore.finished(), isEmpty);
        await localAccSignUp(email: 'b@b.com', name: 'Viewer B');
        expect(await WatchlistStore.all(), isEmpty);
        expect(await ResumeStore.forSync(), isEmpty);
        expect(await ResumeStore.finished(), isEmpty);
        expect(await PlaybackSyncQueue.instance.pending, isEmpty);
        await WatchlistStore.add(contentUrl: '/b', title: 'B film');
        await LocalAuthPath.signOut();
        expect(
          await LocalAuthPath.signIn(email: 'a@b.com', password: 'secret12'),
          isNull,
        );
        expect((await WatchlistStore.all()).single.title, 'A film');
        expect((await ResumeStore.forSync()).single.title, 'A film');
        expect((await ResumeStore.finished()).single.title, 'A finished');
        expect(await PlaybackSyncQueue.instance.hasPending, isTrue);
        expect(
          await LocalAuthPath.signIn(email: 'b@b.com', password: 'wrong'),
          isNotNull,
        );
        expect(AccountDataScope.owner, 'a@b.com');
        expect((await WatchlistStore.all()).single.title, 'A film');
        expect(
          await LocalAuthPath.signIn(email: 'b@b.com', password: 'secret12'),
          isNull,
        );
        expect((await WatchlistStore.all()).single.title, 'B film');
        expect(await ResumeStore.forSync(), isEmpty);
        expect(await PlaybackSyncQueue.instance.pending, isEmpty);
      },
    );
  });

  test(
    'email change rebinds pending playback writes and keeps history',
    () async {
      await localAccSignUp(email: 'old@example.com');
      await ResumeStore.save(
        title: 'Film',
        isSeries: false,
        position: const Duration(minutes: 6),
        duration: const Duration(minutes: 90),
      );
      final oldKey = AccountDataScope.key(PlaybackSyncQueue.prefsKey);
      expect(
        await LocalAccountStore.changeEmail(
          newEmail: 'new@example.com',
          password: 'secret12',
        ),
        isNull,
      );
      await ResumeStore.save(
        title: 'Film',
        isSeries: false,
        position: const Duration(minutes: 8),
        duration: const Duration(minutes: 90),
      );
      expect(AccountDataScope.owner, 'new@example.com');
      PlaybackSyncQueue.resetForAccountChange();
      final rows = await PlaybackSyncQueue.instance.pending;
      expect(
        rows.single.entry['pos'],
        const Duration(minutes: 8).inMilliseconds,
      );
      expect(
        (await SharedPreferences.getInstance()).containsKey(oldKey),
        isFalse,
      );
      expect(
        (await ResumeStore.forSync()).single.positionMs,
        const Duration(minutes: 8).inMilliseconds,
      );
    },
  );

  test(
    'cloud password confirmation does not depend on a cached password',
    () async {
      await localAccSignUp(email: 'viewer@example.com');
      expect(
        (await SharedPreferences.getInstance()).containsKey(
          'local_account_password',
        ),
        isFalse,
      );
      expect(await LocalAccountStore.verifyPassword('wrong'), isFalse);
      expect(await LocalAccountStore.verifyPassword('secret12'), isTrue);
    },
  );

  group('local sign in', () {
    test('gates the app before any account exists', () async {
      expect(await LocalAuthPath.canEnter(), isFalse);
      expect(
        await LocalAuthPath.signIn(email: 'a@b.com', password: 'secret12'),
        isNotNull,
      );
    });

    test('accepts the right password and rejects a wrong one', () async {
      await localAccSignUp(
        email: 'a@b.com',
        password: 'secret12',
        name: 'Badr',
      );
      await LocalAuthPath.signOut();
      expect(await LocalAuthPath.canEnter(), isFalse);

      expect(
        await LocalAuthPath.signIn(email: 'a@b.com', password: 'wrong'),
        isNotNull,
      );
      expect(
        await LocalAuthPath.signIn(email: 'a@b.com', password: 'secret12'),
        isNull,
      );
      expect(await LocalAuthPath.canEnter(), isTrue);
    });

    test('e-mail matching ignores case', () async {
      await localAccSignUp(
        email: 'A@B.com',
        password: 'secret12',
        name: 'Badr',
      );
      await LocalAuthPath.signOut();
      expect(
        await LocalAuthPath.signIn(email: 'a@b.COM', password: 'secret12'),
        isNull,
      );
    });

    test('sign-out keeps the account for the next sign-in', () async {
      await localAccSignUp(
        email: 'a@b.com',
        password: 'secret12',
        name: 'Badr',
      );
      await LocalAuthPath.signOut();
      expect(await LocalAccountStore.current(), isNotNull);
      expect(await LocalAuthPath.canEnter(), isFalse);
    });
  });
}

/// In-memory cloud boundary: tests exercise the configured subscription path
/// without contacting Firebase or relying on live account credentials.
class _FakeCloudAccount extends CloudAccount {
  _FakeCloudAccount() : super.forTesting();

  final Map<String, ({String password, String name, String avatar})> _accounts =
      {};
  String? _signedInEmail;

  @override
  Future<bool> register({
    required String email,
    required String password,
    required String name,
    required String avatarUrl,
    required DateTime createdAt,
    bool requireNew = false,
  }) async {
    if (requireNew && _accounts.containsKey(email)) return false;
    _accounts[email] = (password: password, name: name, avatar: avatarUrl);
    _signedInEmail = email;
    return true;
  }

  @override
  Future<bool> signIn(
    String email,
    String password, {
    bool allowCreate = true,
  }) async {
    final normalized = email.toLowerCase();
    final account = _accounts[normalized];
    if (account == null || account.password != password) return false;
    _signedInEmail = normalized;
    return true;
  }

  @override
  Future<({String name, String avatar})?> fetchProfile() async {
    final account = _accounts[_signedInEmail];
    return account == null
        ? null
        : (name: account.name, avatar: account.avatar);
  }

  @override
  Future<String?> changeEmail({
    required String newEmail,
    required String password,
  }) async {
    final previous = _accounts[_signedInEmail];
    if (previous == null || previous.password != password) {
      return 'Wrong password';
    }
    _accounts.remove(_signedInEmail);
    _accounts[newEmail] = previous;
    _signedInEmail = newEmail;
    return null;
  }

  @override
  Future<bool> verifyPassword(String password) async =>
      _accounts[_signedInEmail]?.password == password;

  @override
  Future<void> signOut({bool releaseSession = true}) async {
    _signedInEmail = null;
  }

  @override
  Future<void> remove() async {
    _accounts.clear();
    _signedInEmail = null;
  }

  @override
  Future<bool> hydrateLocal({bool force = false}) async => true;

  @override
  void scheduleDataSync({bool watchlistChanged = true}) {}
}

Future<String?> localAccSignUp({
  required String email,
  String password = 'secret12',
  String name = 'Badr',
}) => LocalAuthPath.signUp(email: email, password: password, name: name);
