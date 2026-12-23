import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/features/details/widgets/episodes_section.dart';
import 'package:fasel_plus/services/fasel_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('only explicit Shooflive announcements receive a poster badge', (
    tester,
  ) async {
    final episodes = [
      Episode(
        title: 'إعلان الحلقة 2 مترجمة',
        watchUrl: 'https://s1.shooflive.cyou/episode/preview/servers/',
        source: ContentSource.shooflive,
      ),
      Episode(
        title: 'الحلقة 1 مترجمة',
        watchUrl: 'https://s1.shooflive.cyou/episode/first/servers/',
        source: ContentSource.shooflive,
      ),
      Episode(
        title: 'إعلان الحلقة 3 مترجمة',
        watchUrl: 'https://example.com/watch/third',
      ),
    ];
    final details = ContentDetails(
      title: 'مسلسل',
      description: '',
      imageUrl: '',
      rating: '',
      year: '',
      isSeries: true,
      episodes: episodes,
      source: ContentSource.shooflive,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: EpisodesSection(
              details: details,
              service: FaselService(),
              movie: Movie(
                title: 'مسلسل',
                imageUrl: '',
                contentUrl: 'https://s1.shooflive.cyou/series/show/',
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('إعلان', skipOffstage: false), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.play_fill), findsNWidgets(2));
    expect(find.byIcon(CupertinoIcons.cloud_download), findsNWidgets(2));

    await tester.tap(find.text('إعلان'));
    await tester.pump();
    expect(find.byType(EpisodesSection), findsOneWidget);
    expect(find.byType(Scaffold), findsOneWidget);
  });
}
