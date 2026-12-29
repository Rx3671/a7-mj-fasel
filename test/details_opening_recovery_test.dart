import 'dart:async';

import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/widgets/landscape_poster_art.dart';
import 'package:fasel_plus/features/details/details_page.dart';
import 'package:fasel_plus/features/details/widgets/episodes_section.dart';
import 'package:fasel_plus/services/fasel_service.dart';
import 'package:fasel_plus/services/shooflive_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DetailsService extends Fake implements FaselService {
  int detailsCalls = 0;
  int seasonCalls = 0;
  Future<List<Episode>> Function(String seasonId)? loadSeason;

  @override
  ShoofliveService get shooflive => ShoofliveService();

  @override
  Future<ContentDetails?> fetchDetails(
    String url, {
    String? sourceCategory,
  }) async {
    detailsCalls++;
    return ContentDetails(
      title: 'عنوان تجريبي',
      description: 'قصة تجريبية',
      imageUrl: '',
      rating: '7',
      year: '2026',
      isSeries: false,
    );
  }

  @override
  Future<List<Episode>> fetchSeasonEpisodes(String titleId, String seasonId) {
    seasonCalls++;
    return loadSeason!(seasonId);
  }

  @override
  Future<Map<int, int>> fetchMirrorSeasonViewCounts(String title) async => {};
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final movie = Movie(
    title: 'عنوان تجريبي',
    imageUrl: '',
    contentUrl: 'https://www.faselplus.ac/title/123',
  );

  testWidgets('failed prefetched details can retry with a fresh request', (
    tester,
  ) async {
    final service = _DetailsService();
    final pending = Completer<ContentDetails?>();
    await tester.pumpWidget(
      MaterialApp(
        home: ContentDetailsPage(
          service: service,
          movie: movie,
          prefetchedDetails: pending.future,
        ),
      ),
    );
    pending.completeError(StateError('initial request failed'));
    await tester.pump();
    expect(find.text('فشل تحميل التفاصيل'), findsOneWidget);

    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pump();
    await tester.pump();
    expect(service.detailsCalls, 1);
    expect(find.text('قصة تجريبية'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ShoofLive metadata matches the FaselPlus text rows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(342, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = _DetailsService();
    final details = ContentDetails(
      title: 'مسلسل تجريبي',
      description: 'قصة تجريبية',
      imageUrl: '',
      rating: '',
      year: '2026',
      isSeries: false,
      countries: ['تركيا'],
      genres: ['دراما'],
      languages: ['مدبلج'],
      status: 'مستمر',
      seasonCount: 'موسم واحد',
      episodeCount: 'حلقتان',
      source: ContentSource.shooflive,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ContentDetailsPage(
          service: service,
          movie: Movie(
            title: details.title,
            imageUrl: '',
            contentUrl: 'https://ds1.shooflive.cfd/series/example/',
            source: ContentSource.shooflive,
          ),
          prefetchedDetails: Future.value(details),
        ),
      ),
    );
    await tester.pump();

    final metadata = tester.widget<Text>(
      find.text(
        '2026  ·  تركيا  ·  دراما  ·  مدبلج  ·  مستمر  ·  موسم واحد  ·  حلقتان',
      ),
    );
    expect(metadata.style?.color, CupertinoColors.systemGrey);
    expect(find.byIcon(Icons.public_outlined), findsNothing);
    expect(find.byIcon(Icons.calendar_month_outlined), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.image is AssetImage &&
            (widget.image as AssetImage).assetName == 'assets/images/imdb.png',
      ),
      findsNothing,
      reason: 'ShoofLive has no IMDb score to label',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed initial season request does not crash details content', (
    tester,
  ) async {
    final service = _DetailsService()
      ..loadSeason = (_) async => throw StateError('connection lost');
    final details = ContentDetails(
      title: 'مسلسل تجريبي',
      description: '',
      imageUrl: '',
      rating: '',
      year: '',
      isSeries: true,
      seasons: [
        Season(id: '1', name: 'الموسم 1'),
        Season(id: '2', name: 'الموسم 2'),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EpisodesSection(
            details: details,
            service: service,
            movie: movie,
            initialSeasonId: '2',
          ),
        ),
      ),
    );
    await tester.pump();
    expect(service.seasonCalls, 1);
    expect(find.byType(EpisodesSection), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
