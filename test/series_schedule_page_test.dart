import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/features/home/series_schedule_page.dart';
import 'package:fasel_plus/services/episode_reminder_service.dart';
import 'package:fasel_plus/services/series_schedule_service.dart';
import 'package:fasel_plus/services/fasel_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeScheduleService extends SeriesScheduleService {
  _FakeScheduleService(this.entries, {this.fail = false});

  final List<SeriesScheduleEntry> entries;
  final bool fail;

  @override
  Future<List<SeriesScheduleEntry>> fetchWeeklySchedule({
    bool forceRefresh = false,
  }) async {
    if (fail) throw StateError('fixture failure');
    return entries;
  }
}

SeriesScheduleEntry _entry(
  String title,
  String episode,
  int weekday, {
  String posterUrl = '',
}) {
  return SeriesScheduleEntry.create(
    title: title,
    episode: episode,
    posterUrl: posterUrl,
    seriesUrl: 'https://example.test/series/$weekday-${title.length}',
    weekday: weekday,
  );
}

void main() {
  final referenceDate = DateTime(2026, 12, 26); // Saturday

  Future<void> pumpSchedule(
    WidgetTester tester, {
    required List<SeriesScheduleEntry> entries,
    bool fail = false,
    Size viewport = const Size(390, 844),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(
          textTheme: ThemeData.dark().textTheme.apply(
            fontFamily: 'ThmanyahSans',
          ),
          scaffoldBackgroundColor: AppColors.background,
        ),
        builder: (context, child) {
          return MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          );
        },
        home: SeriesSchedulePage(
          service: FaselService(),
          scheduleService: _FakeScheduleService(entries, fail: fail),
          initialDate: referenceDate,
          reminderLoader: () async => const <EpisodeReminder>[],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows tappable posters with series and episode labels', (
    tester,
  ) async {
    await pumpSchedule(
      tester,
      entries: [
        _entry(
          'ورود وذنوب',
          'الحلقة ٤٧',
          DateTime.saturday,
          posterUrl: 'poster-one.jpg',
        ),
        _entry(
          'جيل جونون',
          'الحلقة ٢٣٧',
          DateTime.saturday,
          posterUrl: 'poster-two.jpg',
        ),
        _entry(
          'وادي الذئاب',
          'الحلقة ٥٠',
          DateTime.saturday,
          posterUrl: 'poster-three.jpg?size=small',
        ),
        _entry(
          'الأوراق المتساقطة في يوم العرض',
          'الحلقة ١٩٣',
          DateTime.saturday,
          posterUrl: 'poster-three.jpg?size=large',
        ),
      ],
      viewport: const Size(320, 740),
      textScale: 1.25,
    );

    expect(find.text('مواعيد الحلقات'), findsOneWidget);
    expect(find.text('حلقات السبت'), findsOneWidget);
    expect(find.byType(AppCachedImage), findsNWidgets(3));
    for (final day in [
      'الإثنين',
      'الثلاثاء',
      'الأربعاء',
      'الخميس',
      'الجمعة',
      'السبت',
      'الأحد',
    ]) {
      expect(find.text(day), findsOneWidget);
    }
    expect(find.text('26'), findsOneWidget);
    expect(find.text('٢٦'), findsNothing);
    expect(find.text('اعرف مواعيد عرض حلقاتك هذا الأسبوع.'), findsNothing);
    expect(find.text('ورود وذنوب'), findsOneWidget);
    expect(find.text('جيل جونون'), findsOneWidget);
    expect(find.text('الحلقة ٤٧'), findsOneWidget);
    expect(find.textContaining('شووف لايف'), findsNothing);

    final firstPoster = tester.getRect(find.byType(AppCachedImage).at(0));
    final secondPoster = tester.getRect(find.byType(AppCachedImage).at(1));
    expect((firstPoster.top - secondPoster.top).abs(), lessThan(1));
    expect(firstPoster.left, isNot(secondPoster.left));
    expect(firstPoster.height / firstPoster.width, lessThan(1.4));
    expect(
      tester.getRect(find.byKey(const ValueKey('schedule-back-button'))).right,
      greaterThan(300),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('day selection and followed view remain usable', (tester) async {
    await pumpSchedule(
      tester,
      entries: [
        _entry('ورود وذنوب', 'الحلقة ٤٧', DateTime.saturday),
        _entry('حكاية ليل طويل', 'الحلقة ٨', DateTime.monday),
      ],
    );

    await tester.tap(find.text('الإثنين'));
    await tester.pumpAndSettle();
    expect(find.text('حلقات الإثنين'), findsOneWidget);
    expect(find.byType(AppCachedImage), findsOneWidget);

    await tester.tap(find.text('متابعاتي'));
    await tester.pumpAndSettle();
    expect(find.text('لا توجد مسلسلات تتابعها'), findsOneWidget);
    await tester.tap(find.text('عرض الجدول'));
    await tester.pumpAndSettle();
    expect(find.text('حلقات الإثنين'), findsOneWidget);
  });

  testWidgets('empty schedule has a clear recovery action', (tester) async {
    await pumpSchedule(tester, entries: const []);

    expect(find.text('لا توجد عروض في هذا اليوم'), findsOneWidget);
    expect(find.text('تحديث الجدول'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('load failure is readable on a narrow, enlarged viewport', (
    tester,
  ) async {
    await pumpSchedule(
      tester,
      entries: const [],
      fail: true,
      viewport: const Size(320, 740),
      textScale: 1.25,
    );

    expect(find.text('تعذر تحميل المواعيد'), findsOneWidget);
    expect(find.text('إعادة المحاولة'), findsOneWidget);
    expect(find.textContaining('شووف لايف'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
