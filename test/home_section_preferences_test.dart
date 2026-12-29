import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/services/home_section_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('all sections are visible by default', () async {
    final preferences = HomeSectionPreferences();

    await preferences.load();

    expect(preferences.isLoaded, isTrue);
    expect(preferences.hiddenIds, isEmpty);
  });

  test('hidden section ids persist and load in a new store', () async {
    final preferences = HomeSectionPreferences();
    const sectionId = 'slider:latest';

    await preferences.setHidden(sectionId, true);

    final reloaded = HomeSectionPreferences();
    await reloaded.load();

    expect(reloaded.isHidden(sectionId), isTrue);
  });

  test('show all clears persisted hidden section ids', () async {
    final preferences = HomeSectionPreferences();
    await preferences.setHidden('slider:latest', true);
    await preferences.setHidden('shooflive:arabic-series', true);

    await preferences.showAll();

    expect(preferences.hiddenIds, isEmpty);
    final reloaded = HomeSectionPreferences();
    await reloaded.load();
    expect(reloaded.hiddenIds, isEmpty);
  });

  test(
    'continue watching ignores old hidden preferences and stays visible',
    () async {
      SharedPreferences.setMockInitialValues({
        'hidden_home_sections_v1': [
          'home:featured',
          HomeSectionPreferences.continueWatchingSectionId,
        ],
      });
      final preferences = HomeSectionPreferences();

      await preferences.load();
      expect(preferences.hiddenIds, isEmpty);
      await preferences.setHidden(
        HomeSectionPreferences.continueWatchingSectionId,
        true,
      );

      expect(
        preferences.isHidden(HomeSectionPreferences.continueWatchingSectionId),
        isFalse,
      );
    },
  );

  test('server continue-watching rows share one preference id', () {
    expect(
      HomeSectionPreferences.sliderSectionId(
        title: 'أكمل المشاهدة',
        requestKey: 'resume-row',
      ),
      HomeSectionPreferences.continueWatchingSectionId,
    );
  });
}
