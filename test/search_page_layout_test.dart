import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/responsive_widgets.dart';
import 'package:fasel_plus/features/search/search_page.dart';
import 'package:fasel_plus/services/fasel_service.dart';

class _SearchService extends Fake implements FaselService {
  @override
  Future<List<Movie>> searchShooflive(String query, {int page = 1}) async {
    const titles = [
      'مسلسل هذا البحر سوف يفيض',
      'مسلسل صيف جاف',
      'مسلسل ورود وذنوب',
      'مسلسل حياة الآخرين',
      'مسلسل قلب شجاع',
    ];
    return [
      for (var index = 0; index < titles.length; index++)
        Movie(
          title: titles[index],
          imageUrl: '',
          contentUrl: 'https://shooflive.watch/series/result-$index/',
          source: ContentSource.shooflive,
        ),
    ];
  }
}

void main() {
  testWidgets('Shooflive search uses FaselPlus-style portrait posters', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: SearchPage(service: _SearchService()),
        ),
      ),
    );

    await tester.tap(find.text('مسلسلات وأفلام تركية وعربية'));
    await tester.pump();
    await tester.enterText(find.byType(CupertinoTextField), 'البحر');
    await tester.tap(find.text('بحث'));
    await tester.pumpAndSettle();

    expect(find.byType(PosterCard), findsNWidgets(5));
    expect(find.text('نتائج البحث'), findsNothing);
    expect(find.text('5'), findsNothing);
    expect(
      tester
          .widgetList<AppCachedImage>(find.byType(AppCachedImage))
          .every((image) => image.fit == BoxFit.cover),
      isTrue,
    );

    final posters = find.byType(PosterCard);
    final firstPosterSize = tester.getSize(posters.first);
    expect(
      firstPosterSize.height,
      closeTo(firstPosterSize.width / AppSizes.posterAspectRatio, 0.1),
    );
    final sourceSwitch = find.byWidgetPredicate(
      (widget) => widget is CupertinoSlidingSegmentedControl<Object>,
    );
    final gap =
        tester.getTopLeft(posters.first).dy -
        tester.getBottomLeft(sourceSwitch).dy;
    expect(gap, inInclusiveRange(0, 24));
  });
}
