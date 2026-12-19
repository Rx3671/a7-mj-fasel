import 'dart:convert';
import 'dart:io' show Platform;

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/features/profile/account_settings_page.dart';
import 'package:fasel_plus/features/profile/local_backup_page.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Status extends SubscriptionStatusService {
  @override
  Future<SubscriptionSnapshot> load() async => SubscriptionSnapshot(
    status: SubscriptionStatus.active,
    expiresAt: DateTime.utc(2027, 1, 2, 12),
  );

  @override
  void close() {}
}

class _Cloud extends CloudAccount {
  _Cloud(this.syncedAt) : super.forTesting();
  final DateTime? syncedAt;
  @override
  Future<DateTime?> lastSuccessfulSyncAt() async => syncedAt;
  @override
  Future<bool> init() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final font = FontLoader('ThmanyahSans')
      ..addFont(
        rootBundle.load('assets/fonts/thmanyah_sans/thmanyahsans-Regular.otf'),
      );
    await font.load();
    final icons = FontLoader('packages/cupertino_icons/CupertinoIcons')
      ..addFont(
        rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
      );
    await icons.load();
  });

  setUp(() {
    AccountDataScope.resetForTest();
    SharedPreferences.setMockInitialValues({
      'local_account_signed_in': true,
      'local_account': jsonEncode({
        'email': 'viewer@example.test',
        'name': 'الملف الشخصي للمشاهد',
        'createdAt': '2026-01-01T00:00:00.000Z',
      }),
    });
  });

  testWidgets(
    'backup shows the last successful sync and the never-synced state',
    (tester) async {
      final original = CloudAccount.instance;
      addTearDown(() => CloudAccount.instance = original);
      CloudAccount.instance = _Cloud(DateTime(2026, 12, 8, 14, 5));
      await tester.pumpWidget(MaterialApp(home: const LocalBackupPage()));
      await tester.pump();
      await tester.pump(const Duration(seconds: 13));
      await tester.ensureVisible(
        find.byKey(const ValueKey('last-successful-sync')),
      );
      expect(find.text('2026/12/08 14:05'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      CloudAccount.instance = _Cloud(null);
      await tester.pumpWidget(MaterialApp(home: const LocalBackupPage()));
      await tester.pump();
      await tester.pump(const Duration(seconds: 13));
      await tester.ensureVisible(
        find.byKey(const ValueKey('last-successful-sync')),
      );
      expect(
        find.text('لم تُسجّل مزامنة ناجحة لهذا الحساب بعد'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  Future<void> pumpAccount(WidgetTester tester, Size size, double scale) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.dark,
          fontFamily: 'ThmanyahSans',
          scaffoldBackgroundColor: AppColors.background,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: AccountSettingsPage(subscriptionService: _Status()),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final fixture in [
    (name: 'compact', size: const Size(390, 844), scale: 1.0),
    (name: 'tablet_portrait', size: const Size(834, 1194), scale: 1.0),
    (name: 'tablet_landscape', size: const Size(1194, 834), scale: 1.0),
    (name: 'wide_large_text', size: const Size(1100, 1000), scale: 1.3),
  ]) {
    testWidgets(
      'account controls ${fixture.name} preserve readable hierarchy',
      (tester) async {
        await pumpAccount(tester, fixture.size, fixture.scale);
        expect(tester.takeException(), isNull);
        expect(find.text('الملف الشخصي للمشاهد'), findsOneWidget);
        expect(find.text('تأكيد الهوية'), findsOneWidget);
        expect(find.text('حفظ البريد الإلكتروني'), findsOneWidget);
        await tester.ensureVisible(find.text('حفظ كلمة المرور'));
        await tester.pumpAndSettle();
        expect(find.text('حفظ كلمة المرور').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    // These committed baselines were authored on Windows with bundled fonts.
    // Keep exact pixel comparison in that environment: macOS/Linux render text
    // differently. The layout/interaction checks above still run on every host.
    // Do not loosen the comparator or automatically update goldens in CI.
    testWidgets(
      'account controls ${fixture.name} match Windows golden',
      (tester) async {
        await pumpAccount(tester, fixture.size, fixture.scale);
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(AccountSettingsPage),
          matchesGoldenFile('goldens/account_settings_${fixture.name}.png'),
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
      skip: !Platform.isWindows || fixture.name.startsWith('tablet_'),
    );
  }
}
