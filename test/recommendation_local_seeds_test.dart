import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/fasel_service.dart';
import 'package:fasel_plus/services/recommendation_engine.dart';
import 'package:fasel_plus/services/resume_store.dart';
import 'package:fasel_plus/services/watchlist_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AccountDataScope.resetForTest();
    await AccountDataScope.initialize();
    await AccountDataScope.activate('recommendation-test@example.test');
    await ResumeStore.clear();
    await ResumeStore.clearFinished();
    await WatchlistStore.clear();
  });

  test('recommendation taste inputs come from account-local stores', () async {
    await WatchlistStore.add(
      contentUrl: '/watch/local-favorite',
      title: 'Action adventure favorite',
    );
    await ResumeStore.save(
      title: 'Drama history',
      season: 1,
      episode: 1,
      watchUrl: '/watch/local-history',
      position: const Duration(minutes: 6),
      duration: const Duration(minutes: 40),
    );

    final result = await RecommendationEngine.buildRecommendations(
      service: FaselService(),
      poolCandidates: [
        Movie(
          title: 'Action adventure candidate',
          imageUrl: '',
          contentUrl: '/title/123',
        ),
      ],
    );

    expect(result.tasteProfile['أكشن'], greaterThan(0));
    expect(result.tasteProfile['مغامرة'], greaterThan(0));
    expect(result.tasteProfile['دراما'], greaterThan(0));
  });
}
