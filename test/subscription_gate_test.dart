import 'dart:async';

import 'package:fasel_plus/features/profile/subscription_gate.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _User implements User {
  @override
  String get uid => 'member';
  @override
  String get email => 'member@example.test';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Account implements SubscriptionGateAccount {
  final events = StreamController<User?>.broadcast();
  @override
  User? currentUser = _User();
  @override
  Stream<User?> get changes => events.stream;
  @override
  Future<bool> initialize() async => true;
  @override
  Future<bool> matchesLocalAccount(User user) async => true;
}

class _Access extends SubscriptionAccess {
  int checks = 0;
  int sessionStarts = 0;
  bool closed = false;
  Future<SubscriptionCheck> Function()? response;
  static const active = SubscriptionCheck(
    SubscriptionStatus.active,
    validFor: Duration(days: 1),
  );
  @override
  Future<bool> hasSession(User user) async => true;
  @override
  Future<SubscriptionCheck> status(User user) async {
    checks++;
    return response == null ? active : await response!();
  }

  @override
  Future<SubscriptionCheck> startSession(User user) async {
    sessionStarts++;
    return active;
  }

  @override
  void close() {
    closed = true;
    super.close();
  }
}

class _LoadedPage extends StatefulWidget {
  const _LoadedPage({required this.onInit, required this.onDispose});
  final VoidCallback onInit;
  final VoidCallback onDispose;
  @override
  State<_LoadedPage> createState() => _LoadedPageState();
}

class _LoadedPageState extends State<_LoadedPage> {
  int count = 0;
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        Text('loaded $count'),
        TextButton(
          onPressed: () => setState(() => count++),
          child: const Text('increment'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              settings: const RouteSettings(name: 'detail'),
              builder: (_) => const _DetailPage(),
            ),
          ),
          child: const Text('open detail'),
        ),
      ],
    ),
  );
}

class _DetailPage extends StatefulWidget {
  const _DetailPage();
  @override
  State<_DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<_DetailPage> {
  int count = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: TextButton(
      onPressed: () => setState(() => count++),
      child: Text('detail $count'),
    ),
  );
}

void main() {
  late _Account account;
  late _Access access;
  late GlobalKey<NavigatorState> navigator;
  int inits = 0;
  int disposals = 0;

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: SubscriptionGate(
          account: account,
          access: access,
          content: (_) =>
              _LoadedPage(onInit: () => inits++, onDispose: () => disposals++),
          onSignOut: (_) async {},
        ),
      ),
    );
    await tester.pump();
    account.events.add(account.currentUser);
    await tester.pump();
    await tester.pump();
  }

  Future<void> resume(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  }

  setUp(() {
    account = _Account();
    access = _Access();
    navigator = GlobalKey<NavigatorState>();
    inits = 0;
    disposals = 0;
    SubscriptionGate.playbackBlocked.value = false;
  });
  tearDown(() async => account.events.close());

  testWidgets(
    'cold open checks once; no 15-second polling; resume is singleflight',
    (tester) async {
      await mount(tester);
      expect(access.checks, 1);
      expect(find.text('loaded 0'), findsOneWidget);
      await tester.pump(const Duration(minutes: 1));
      expect(access.checks, 1);
      final pending = Completer<SubscriptionCheck>();
      access.response = () => pending.future;
      await resume(tester);
      expect(access.checks, 2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      account.events.add(account.currentUser);
      await tester.pump();
      expect(access.checks, 2);
      expect(find.text('loaded 0'), findsOneWidget);
      pending.complete(_Access.active);
      await tester.pump();
      expect(inits, 1);
      expect(disposals, 0);
      await tester.pumpWidget(const SizedBox());
      expect(access.closed, isTrue);
    },
  );

  testWidgets(
    'failure and recovery preserve current route and mounted loaded data',
    (tester) async {
      await mount(tester);
      await tester.tap(find.text('increment'));
      await tester.pump();
      await tester.tap(find.text('open detail'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('detail 0'));
      await tester.pump();
      access.response = () async =>
          const SubscriptionCheck(SubscriptionStatus.unavailable);
      await resume(tester);
      await tester.pumpAndSettle();
      expect(find.text('إعادة التحقق'), findsOneWidget);
      expect(find.byType(_DetailPage, skipOffstage: false), findsOneWidget);
      expect(inits, 1);
      expect(disposals, 0);
      access.response = () async => _Access.active;
      await tester.tap(find.text('إعادة التحقق'));
      await tester.pumpAndSettle();
      expect(find.text('detail 1'), findsOneWidget);
      expect(navigator.currentState!.canPop(), isTrue);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('loaded 1'), findsOneWidget);
      expect(inits, 1);
      expect(disposals, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a timed-out resume check can recover without rebuilding content',
    (tester) async {
      await mount(tester);
      final pending = Completer<SubscriptionCheck>();
      access.response = () => pending.future;
      await resume(tester);
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.text('إعادة التحقق'), findsOneWidget);
      expect(inits, 1);
      expect(disposals, 0);
      access.response = () async => _Access.active;
      await tester.tap(find.text('إعادة التحقق'));
      await tester.pumpAndSettle();
      expect(find.text('loaded 0'), findsOneWidget);
      pending.complete(const SubscriptionCheck(SubscriptionStatus.expired));
      await tester.pump();
      expect(find.text('loaded 0'), findsOneWidget);
      expect(find.text('انتهى الاشتراك'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a denial pauses playback in place and recovery clears it', (
    tester,
  ) async {
    await mount(tester);
    expect(SubscriptionGate.playbackBlocked.value, isFalse);
    access.response = () async =>
        const SubscriptionCheck(SubscriptionStatus.unavailable);
    await resume(tester);
    await tester.pumpAndSettle();
    // Playback owners pause on this signal; the page itself is never disposed.
    expect(SubscriptionGate.playbackBlocked.value, isTrue);
    expect(disposals, 0);
    access.response = () async => _Access.active;
    await tester.tap(find.text('إعادة التحقق'));
    await tester.pumpAndSettle();
    expect(SubscriptionGate.playbackBlocked.value, isFalse);
    expect(find.text('loaded 0'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(SubscriptionGate.playbackBlocked.value, isFalse);
  });

  testWidgets('disposing a denied gate removes only its blocker safely', (
    tester,
  ) async {
    await mount(tester);
    access.response = () async =>
        const SubscriptionCheck(SubscriptionStatus.required);
    await resume(tester);
    await tester.pumpAndSettle();
    expect(
      find.text('هذا الحساب بلا اشتراك. أدخل كود الاشتراك للمتابعة.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(disposals, 1);
    expect(access.closed, isTrue);
  });

  testWidgets(
    'pending check completion after dispose cannot rebuild or navigate',
    (tester) async {
      await mount(tester);
      final pending = Completer<SubscriptionCheck>();
      access.response = () => pending.future;
      await resume(tester);
      await tester.pumpWidget(const SizedBox());
      pending.complete(_Access.active);
      await tester.pump();
      expect(access.closed, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
