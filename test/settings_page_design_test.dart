import 'dart:io' show Platform;

import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/features/profile/settings_page.dart';
import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  for (final fixture in [
    (name: 'compact', size: const Size(390, 844), scale: 1.0),
    (name: 'wide_large_text', size: const Size(1100, 1000), scale: 1.3),
  ]) {
    testWidgets('settings page ${fixture.name} stays readable', (tester) async {
      SharedPreferences.setMockInitialValues({});
      AccountDataScope.resetForTest();
      tester.view.physicalSize = fixture.size;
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
            ).copyWith(textScaler: TextScaler.linear(fixture.scale)),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
          ),
          home: SettingsPage(
            service: FaselService(),
            profile: UserProfile(uuid: 'guest', name: 'ضيف', avatarUrl: ''),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SettingsPage), findsOneWidget);
      expect(find.text('الإعدادات'), findsOneWidget);
      expect(find.text('ملفك'), findsOneWidget);
      expect(find.text('ضيف'), findsNWidgets(2));
      expect(
        tester.getTopLeft(find.text('الحساب')).dy,
        lessThan(tester.getTopLeft(find.text('المشاهدة')).dy),
      );
      expect(
        tester.getTopLeft(find.text('المشاهدة')).dy,
        lessThan(tester.getTopLeft(find.text('الواجهة الرئيسية')).dy),
      );
      expect(
        tester.widget<CupertinoSwitch>(find.byType(CupertinoSwitch)).onChanged,
        isNull,
      );
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(SettingsPage),
        matchesGoldenFile('goldens/settings_main_${fixture.name}.png'),
      );
      await tester.scrollUntilVisible(
        find.text('البيانات والدعم'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('البيانات والدعم'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }, skip: !Platform.isWindows);
  }
}
