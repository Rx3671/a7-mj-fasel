import 'dart:convert';
import 'dart:io' show Platform;

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/features/profile/account_settings_page.dart';
import 'package:fasel_plus/features/profile/account_information_page.dart';
import 'package:fasel_plus/features/profile/local_backup_page.dart';
import 'package:fasel_plus/features/profile/devices_management_page.dart';
import 'package:fasel_plus/features/profile/subscription_management_page.dart';
import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Status extends SubscriptionStatusService {
  _Status() : super();

  @override
  Future<SubscriptionSnapshot> load() async => SubscriptionSnapshot(
    status: SubscriptionStatus.active,
    expiresAt: DateTime.utc(2027, 1, 2, 12),
  );

  @override
  Future<DeviceListResult?> devices() async => const DeviceListResult(
    devices: [
      SubscriptionDevice(
        id: '11111111-1111-4111-8111-111111111111',
        platform: 'Android',
        name: 'هاتف الاختبار',
        isStreamingDevice: true,
      ),
    ],
    currentDeviceId: '11111111-1111-4111-8111-111111111111',
    ok: true,
  );

  @override
  void close() {}
}

class _MutableStatus extends _Status {
  String selectedId = '11111111-1111-4111-8111-111111111111';

  @override
  Future<DeviceListResult?> devices() async => DeviceListResult(
    devices: [
      SubscriptionDevice(
        id: '11111111-1111-4111-8111-111111111111',
        platform: 'Android',
        name: 'هاتف الاختبار',
        isStreamingDevice: selectedId == '11111111-1111-4111-8111-111111111111',
      ),
      SubscriptionDevice(
        id: '22222222-2222-4222-8222-222222222222',
        platform: 'iOS',
        name: 'جهاز العرض',
        isStreamingDevice: selectedId == '22222222-2222-4222-8222-222222222222',
      ),
    ],
    currentDeviceId: '11111111-1111-4111-8111-111111111111',
    ok: true,
  );

  @override
  Future<bool> selectStreamingDevice(String deviceId) async {
    selectedId = deviceId;
    return true;
  }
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
          colorScheme: ColorScheme.fromSeed(
            seedColor: AppColors.primary,
            brightness: Brightness.dark,
          ),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const AccountSettingsPage(serviceFactory: _Status.new),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('account settings opens three focused management pages', (
    tester,
  ) async {
    await pumpAccount(tester, const Size(390, 844), 1);
    expect(find.text('إدارة الاشتراك'), findsOneWidget);
    expect(find.text('الأجهزة'), findsOneWidget);
    expect(find.text('معلومات الحساب'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-delete-account')),
      findsOneWidget,
    );
    expect(find.textContaining('السحابة'), findsNothing);
    expect(find.textContaining('جهاز البث'), findsNothing);
    expect(find.text('حفظ البريد الإلكتروني'), findsNothing);
    expect(find.text('تجديد الاشتراك'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('settings-subscription')));
    await tester.pumpAndSettle();
    expect(find.byType(SubscriptionManagementPage), findsOneWidget);
    expect(find.text('تجديد الاشتراك'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('settings-devices')));
    await tester.pumpAndSettle();
    expect(find.byType(DevicesManagementPage), findsOneWidget);
    expect(find.text('هاتف الاختبار'), findsOneWidget);
    expect(find.text('1 من 3'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('settings-account-info')));
    await tester.pumpAndSettle();
    expect(find.byType(AccountInformationPage), findsOneWidget);
    expect(find.text('حفظ البريد الإلكتروني'), findsOneWidget);
    expect(find.text('حفظ كلمة المرور'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('account deletion asks for confirmation before any action', (
    tester,
  ) async {
    await pumpAccount(tester, const Size(390, 844), 1);
    await tester.tap(find.byKey(const ValueKey('settings-delete-account')));
    await tester.pumpAndSettle();
    expect(find.text('حذف الحساب نهائيًا؟'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountSettingsPage), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('device radio changes the only permitted streaming device', (
    tester,
  ) async {
    final service = _MutableStatus();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.dark,
          fontFamily: 'ThmanyahSans',
          colorScheme: ColorScheme.fromSeed(
            seedColor: AppColors.primary,
            brightness: Brightness.dark,
          ),
        ),
        home: DevicesManagementPage(subscriptionService: service),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Android · مسموح بالبث'), findsOneWidget);

    await tester.tap(
      find.byKey(
        const ValueKey('device-radio-22222222-2222-4222-8222-222222222222'),
      ),
    );
    await tester.pumpAndSettle();
    expect(service.selectedId, '22222222-2222-4222-8222-222222222222');
    expect(find.text('iOS · مسموح بالبث'), findsOneWidget);
    expect(find.text('Android · مسموح بالبث'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('backup shows last sync and never-synced state', (tester) async {
    final original = CloudAccount.instance;
    addTearDown(() => CloudAccount.instance = original);
    CloudAccount.instance = _Cloud(DateTime(2026, 12, 8, 14, 5));
    await tester.pumpWidget(const MaterialApp(home: LocalBackupPage()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 13));
    await tester.ensureVisible(
      find.byKey(const ValueKey('last-successful-sync')),
    );
    expect(find.text('2026/12/08 14:05'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    CloudAccount.instance = _Cloud(null);
    await tester.pumpWidget(const MaterialApp(home: LocalBackupPage()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 13));
    await tester.ensureVisible(
      find.byKey(const ValueKey('last-successful-sync')),
    );
    expect(
      find.text('ما تمت مزامنة بيانات هذا الحساب بنجاح للحين.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final fixture in [
    (name: 'compact', size: const Size(390, 844), scale: 1.0),
    (name: 'wide_large_text', size: const Size(1100, 1000), scale: 1.3),
  ]) {
    testWidgets('account settings index ${fixture.name} is readable', (
      tester,
    ) async {
      await pumpAccount(tester, fixture.size, fixture.scale);
      expect(tester.takeException(), isNull);
      expect(find.byType(ListTile), findsNWidgets(3));
      expect(find.text('الملف الشخصي للمشاهد'), findsOneWidget);
      expect(find.text('إعدادات الحساب'), findsOneWidget);
      expect(find.text('إدارة الحساب والسحابة'), findsNothing);
      expect(find.text('معلومات الحساب'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings-delete-account')),
        findsOneWidget,
      );
      expect(find.textContaining('السحابة'), findsNothing);
      expect(find.textContaining('جهاز البث'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    // Committed goldens use Windows fonts. Other hosts still run layout and
    // navigation assertions but skip pixel comparison for font-render variance.
    testWidgets(
      'account settings index ${fixture.name} matches Windows golden',
      (tester) async {
        await pumpAccount(tester, fixture.size, fixture.scale);
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(AccountSettingsPage),
          matchesGoldenFile('goldens/settings_redesigned_${fixture.name}.png'),
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
      skip: !Platform.isWindows,
    );
  }
}
