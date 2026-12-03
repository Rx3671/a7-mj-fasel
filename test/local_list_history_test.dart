import 'package:fasel_plus/features/profile/local_list_page.dart';
import 'package:fasel_plus/services/resume_store.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> seed() => ResumeStore.save(
    title: 'مسلسل X',
    season: 1,
    episode: 2,
    posterUrl: 'https://cdn.example/poster.jpg',
    watchUrl: 'https://www.faselplus.ac/watch/9?episode_id=8',
    isSeries: true,
    position: const Duration(minutes: 5),
    duration: const Duration(minutes: 40),
  );

  Future<void> mount(WidgetTester tester, LocalListMode mode) async {
    await tester.pumpWidget(MaterialApp(home: LocalListPage(mode: mode)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump();
  }

  testWidgets('continue watching/history rows: episode, X delete, no timeline', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await seed();

    // Continue watching shows the exact episode and where it stopped.
    await mount(tester, LocalListMode.continueWatching);
    expect(find.text('مسلسل X'), findsOneWidget);
    expect(find.textContaining('الموسم 1 • الحلقة 2'), findsOneWidget);
    expect(find.textContaining('توقّفت عند'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.xmark), findsOneWidget);

    // The X removes the entry from storage and from the list.
    await tester.tap(find.byIcon(CupertinoIcons.xmark));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(await ResumeStore.all(), isEmpty);
    expect(find.text('لا يوجد عنوان قيد المشاهدة'), findsOneWidget);

    // History is a content list: same title/episode, but no position timeline.
    await seed();
    await mount(tester, LocalListMode.history);
    expect(find.text('مسلسل X'), findsOneWidget);
    expect(find.textContaining('الموسم 1 • الحلقة 2'), findsOneWidget);
    expect(find.textContaining('توقّفت'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byIcon(CupertinoIcons.xmark), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });
}
