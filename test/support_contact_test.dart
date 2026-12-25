import 'package:fasel_plus/features/profile/settings_page.dart';
import 'package:fasel_plus/services/services.dart';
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
        find.text('قناة MJ TV'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('قناة MJ TV'), findsOneWidget);
      expect(find.text('انضم إلى القناة على تيليجرام'), findsOneWidget);
      await tester.ensureVisible(find.text('قناة MJ TV'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('قناة MJ TV'));
      await tester.pump();
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(find.text('قناة MJ TV'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('هذا التطبيق مستقل.'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('هذا التطبيق مستقل.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
