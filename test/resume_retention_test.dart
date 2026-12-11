import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/resume_store.dart';

/// Local playback records remain until the viewer explicitly removes them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('records older than 40 days remain available locally', () async {
    final fresh = ResumeEntry(
      key: 'fresh',
      title: 'Fresh',
      positionMs: 10 * 60 * 1000,
      durationMs: 60 * 60 * 1000,
      updatedAt: DateTime.now().subtract(const Duration(days: 5)),
    );
    final old = ResumeEntry(
      key: 'old',
      title: 'Old',
      positionMs: 10 * 60 * 1000,
      durationMs: 60 * 60 * 1000,
      updatedAt: DateTime.now().subtract(const Duration(days: 41)),
    );

    await ResumeStore.restore(fresh.toJson());
    await ResumeStore.restore(old.toJson());

    expect(
      (await ResumeStore.all()).map((e) => e.key),
      containsAll(<String>['fresh', 'old']),
    );
    expect(await ResumeStore.purgeExpired(), 0);
    expect((await ResumeStore.forSync()).map((e) => e.key), contains('old'));
  });

  test('old finished titles remain available locally', () async {
    final old = ResumeEntry(
      key: 'finished-old',
      title: 'Old Show',
      positionMs: 60 * 60 * 1000,
      durationMs: 60 * 60 * 1000,
      updatedAt: DateTime.now().subtract(const Duration(days: 41)),
    );
    await ResumeStore.restoreFinished(old.toJson());

    expect(
      (await ResumeStore.finished()).map((e) => e.key),
      contains('finished-old'),
    );
    expect(await ResumeStore.purgeExpired(), 0);
  });

  test('purge compatibility call is safe on an empty store', () async {
    expect(await ResumeStore.purgeExpired(), 0);
    expect(await ResumeStore.all(), isEmpty);
    expect(await ResumeStore.finished(), isEmpty);
  });
}
