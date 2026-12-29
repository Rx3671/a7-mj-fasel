import 'package:fasel_plus/features/profile/local_backup_page.dart';
import 'package:fasel_plus/features/profile/settings_page.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'settings opens the channel directly and shows independence notice',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      expect(SettingsPage.channelUrl, 'https://t.me/mjtvapp');
      await tester.pumpWidget(
        MaterialApp(home: SettingsPage(service: FaselService())),
      );
      await tester.pump();
      await tester.scrollUntilVisible(
        find.text('قناة MJTV'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('قناة MJTV'), findsOneWidget);
      expect(find.text('تابع قناة MJTV على تيليجرام.'), findsOneWidget);
      await tester.ensureVisible(find.text('قناة MJTV'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('قناة MJTV'));
      await tester.pump();
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(find.text('قناة MJTV'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('فاصل+ تطبيق مستقل عن موقع فاصل.'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('فاصل+ تطبيق مستقل عن موقع فاصل.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('guest cannot open the backup screen from settings', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(home: SettingsPage(service: FaselService())),
    );
    await tester.pumpAndSettle();

    final backup = find.text('النسخة الاحتياطية');
    await tester.scrollUntilVisible(
      backup,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.text('سجّل الدخول عشان تستخدم النسخة الاحتياطية.'),
      findsOneWidget,
    );

    await tester.tap(backup);
    await tester.pump();
    expect(find.byType(LocalBackupPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('guest cannot use watch settings controls', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(home: SettingsPage(service: FaselService())),
    );
    await tester.pumpAndSettle();

    for (final label in [
      'متابعة المشاهدة',
      'تمت مشاهدتها',
      'سجل المشاهدة',
      'التنزيلات',
    ]) {
      final action = find.text(label);
      await tester.scrollUntilVisible(
        action,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(action);
      await tester.pump();
      expect(find.byType(SettingsPage), findsOneWidget, reason: label);
    }

    final resumeSwitch = find.byType(CupertinoSwitch);
    await tester.scrollUntilVisible(
      resumeSwitch,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.widget<CupertinoSwitch>(resumeSwitch).onChanged, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('guest cannot use backup page actions', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(home: LocalBackupPage()));
    await tester.pumpAndSettle();

    for (final label in [
      'إنشاء نسخة احتياطية',
      'استعادة من ملف',
      'مسح السجلات',
    ]) {
      final action = find.text(label);
      await tester.scrollUntilVisible(
        action,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(action);
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing, reason: label);
    }
    expect(tester.takeException(), isNull);
  });
}
