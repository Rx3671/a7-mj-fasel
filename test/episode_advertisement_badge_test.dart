import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/features/details/widgets/episodes_section.dart';
import 'package:fasel_plus/services/fasel_service.dart';
import 'package:fasel_plus/services/resume_store.dart';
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

  testWidgets('Shooflive episodes show resume and watched badges', (
    tester,
  ) async {
    const resumeUrl = 'https://s1.shooflive.cyou/episode/resume/servers/';
    const watchedUrl = 'https://s1.shooflive.cyou/episode/watched/servers/';
    final now = DateTime.utc(2026, 1, 1);
    final details = ContentDetails(
      title: 'مسلسل شوف',
      description: '',
      imageUrl: '',
      rating: '',
      year: '',
      isSeries: true,
      source: ContentSource.shooflive,
      episodes: [
        Episode(
          title: 'حلقة بلا رقم في العنوان',
          watchUrl: resumeUrl,
          source: ContentSource.shooflive,
        ),
        Episode(
          title: 'حلقة بلا رقم في العنوان',
          watchUrl: watchedUrl,
          episodeNumber: 8,
          source: ContentSource.shooflive,
        ),
      ],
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
                title: details.title,
                imageUrl: '',
                contentUrl: 'https://s1.shooflive.cyou/series/show/',
                source: ContentSource.shooflive,
              ),
              resumeEntry: ResumeEntry(
                key: 'series|0|0',
                title: details.title,
                positionMs: 300000,
                durationMs: 1200000,
                updatedAt: now,
                watchUrl: resumeUrl,
              ),
              finishedEntries: [
                ResumeEntry(
                  key: 'series|1|8',
                  title: details.title,
                  season: 1,
                  episode: 8,
                  positionMs: 1200000,
                  durationMs: 1200000,
                  updatedAt: now,
                  watchUrl: 'https://another-host.example/episode/other/',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('أكمل'), findsOneWidget);
    expect(find.text('تمت المشاهدة'), findsOneWidget);
  });

  testWidgets('upcoming series has a designed upcoming empty state', (
    tester,
  ) async {
    final details = ContentDetails(
      title: 'مسلسل قادم',
      description: '',
      imageUrl: '',
      rating: '',
      year: '',
      isSeries: true,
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
                title: details.title,
                imageUrl: '',
                contentUrl: 'https://s1.shooflive.cyou/series/coming-soon/',
                source: ContentSource.shooflive,
                isUpcoming: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('upcoming-episodes-empty-state')),
      findsOneWidget,
    );
    expect(find.text('قريبًا'), findsOneWidget);
    expect(find.text('ستتوفر الحلقات عند طرحها.'), findsOneWidget);
    expect(find.text('لا توجد حلقات'), findsNothing);
  });

  testWidgets('malformed episode URLs do not crash the details list', (
    tester,
  ) async {
    final details = ContentDetails(
      title: 'مسلسل تجريبي',
      description: '',
      imageUrl: '',
      rating: '',
      year: '',
      isSeries: true,
      episodes: [
        Episode(
          title: 'حلقة تجريبية بلا رقم',
          watchUrl: 'https://www.faselplus.ac/watch/%E0%A4%A',
        ),
      ],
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
                title: details.title,
                imageUrl: '',
                contentUrl: 'https://www.faselplus.ac/title/15115',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('حلقة تجريبية بلا رقم'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
