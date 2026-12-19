import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/features/home/turkish_series_page.dart';
import 'package:fasel_plus/services/fasel_service.dart';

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
}
