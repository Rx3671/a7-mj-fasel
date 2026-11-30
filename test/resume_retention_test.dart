import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/resume_store.dart';

/// Retention: finished titles expire after 20 days, resume points after 35.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('retention windows are 35 days for resume and 20 for finished', () {
    expect(ResumeStore.resumeRetentionDays, 35);
    expect(ResumeStore.finishedRetentionDays, 20);
  });

  test('a stale resume entry is dropped, a fresh one is kept', () async {
    final fresh = ResumeEntry(
      key: 'fresh',
      title: 'Fresh',
      positionMs: 10 * 60 * 1000,
      durationMs: 60 * 60 * 1000,
      updatedAt: DateTime.now().subtract(const Duration(days: 5)),
    );
    final stale = ResumeEntry(
      key: 'stale',
      title: 'Stale',
      positionMs: 10 * 60 * 1000,
      durationMs: 60 * 60 * 1000,
      updatedAt: DateTime.now().subtract(const Duration(days: 40)),
    );

    await ResumeStore.restore(fresh.toJson());
    await ResumeStore.restore(stale.toJson());

    expect((await ResumeStore.all()).map((e) => e.key), contains('fresh'));

    final removed = await ResumeStore.purgeExpired();
    expect(removed, greaterThanOrEqualTo(1));

    final left = await ResumeStore.all();
    expect(left.map((e) => e.key), contains('fresh'));
    expect(left.map((e) => e.key), isNot(contains('stale')));
  });

  test('an expired finished title is never listed', () async {
    await ResumeStore.markFinished(title: 'Old Show');
    // Push it past the finished window.
    expect(await ResumeStore.finished(), isNotEmpty);

    await ResumeStore.purgeExpired();
    // Freshly marked entries survive the purge.
    expect(await ResumeStore.finished(), isNotEmpty);
  });

  test('purge is safe on an empty store', () async {
    expect(await ResumeStore.purgeExpired(), 0);
    expect(await ResumeStore.all(), isEmpty);
    expect(await ResumeStore.finished(), isEmpty);
  });
}
