import 'package:fasel_plus/features/profile/contact_page.dart';
import 'package:fasel_plus/features/profile/settings_page.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('contact page identifies MJ TV support and Telegram URL', (
    tester,
  ) async {
    expect(ContactPage.supportUrl, 'https://t.me/pzll0');
    await tester.pumpWidget(const MaterialApp(home: ContactPage()));
    expect(find.text('فريق الدعم'), findsOneWidget);
    expect(find.text('تواصل مع فريق دعم MJ TV'), findsOneWidget);
    expect(find.text('@pzll0 · تلغرام'), findsOneWidget);
    expect(find.text('@faselpluss'), findsNothing);
  });

  testWidgets('settings shows support and developer statement at end', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(home: SettingsPage(service: FaselService())),
    );
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('فريق الدعم (@pzll0)'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('فريق الدعم (@pzll0)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('التطبيق من تطويري وليس من تطوير فاصل بلس'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.text('التطبيق من تطويري وليس من تطوير فاصل بلس'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
