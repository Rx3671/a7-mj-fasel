import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/widgets/responsive_widgets.dart';
import 'package:fasel_plus/features/home/turkish_series_page.dart';
import 'package:fasel_plus/services/fasel_service.dart';
import 'package:fasel_plus/services/shooflive_service.dart';

class _FakeFaselService extends Fake implements FaselService {}

void main() {
  testWidgets('Turkish series page stays available after a catalogue failure', (
    tester,
  ) async {
    var attempts = 0;
    Future<List<Movie>> fetch({int page = 1}) async {
      attempts++;
      if (attempts == 1) throw StateError('offline');
      return const <Movie>[];
    }

    await tester.pumpWidget(
      MaterialApp(
        home: TurkishSeriesPage(
          service: _FakeFaselService(),
          fetchSeries: fetch,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('مسلسلات تركية مترجمة'), findsOneWidget);
    expect(
      find.text('تعذّر تحميل المسلسلات التركية المترجمة.'),
      findsOneWidget,
    );

    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pump();
    expect(attempts, 2);
    expect(
      find.text('لا توجد مسلسلات تركية مترجمة للعرض حاليًا.'),
      findsOneWidget,
    );
  });

  testWidgets('category page loads one non-foreign archive', (tester) async {
    final requested = <ShoofliveSeriesCategory>[];
    Future<List<Movie>> fetch({
      required ShoofliveSeriesCategory category,
      required int page,
    }) async {
      requested.add(category);
      return category == ShoofliveSeriesCategory.arabic && page == 1
          ? [
              Movie(
                title: 'مسلسل عربي',
                imageUrl: '',
                contentUrl: 'https://d7.shooflive.cfd/series/arabic/',
                source: ContentSource.shooflive,
                sourceCategory: category.slug,
                isUpcoming: true,
              ),
            ]
          : const <Movie>[];
    }

    await tester.pumpWidget(
      MaterialApp(
        home: ShoofliveSeriesPage(
          service: _FakeFaselService(),
          initialCategory: ShoofliveSeriesCategory.arabic,
          fetchSeriesForCategory: fetch,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('مسلسلات عربية'), findsOneWidget);
    expect(find.text('لا توجد مسلسلات عربية للعرض حاليًا.'), findsNothing);
    expect(find.text('قريبًا'), findsOneWidget);
    final badgeRect = tester.getRect(
      find.byKey(const ValueKey('poster-upcoming-badge')),
    );
    expect(badgeRect.width, lessThan(60));
    expect(badgeRect.height, lessThan(22));
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    final appBar = tester.widget<AppBar>(find.byType(AppBar));
    expect(scaffold.extendBodyBehindAppBar, isFalse);
    expect(appBar.backgroundColor, Colors.black);
    expect(
      tester.getTopLeft(find.byType(PosterCard)).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.byType(AppBar)).dy),
    );
    expect(requested.first, ShoofliveSeriesCategory.arabic);
    expect(
      requested.every((category) => category == ShoofliveSeriesCategory.arabic),
      isTrue,
    );
    expect(
      ShoofliveSeriesCategory.values.map((category) => category.slug),
      isNot(contains('foreign-series')),
    );
  });
}
