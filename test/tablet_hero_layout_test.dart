import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/features/home/widgets/series_hero_slider.dart';

void main() {
  group('hero height adapts by form factor', () {
    test('phone keeps the existing 72% hero height', () {
      expect(heroHeightForViewport(const Size(390, 844)), 607.68);
    });

    test('tablet portrait leaves room for content shelves', () {
      final height = heroHeightForViewport(const Size(834, 1194));
      expect(height, closeTo(668.64, 0.01));
      expect(height, lessThan(1194 * 0.72));
    });

    test('tablet landscape uses a wider cinematic hero', () {
      final height = heroHeightForViewport(const Size(1194, 834));
      expect(height, closeTo(567.12, 0.01));
      expect(height, greaterThan(834 * 0.56));
    });

    test('short tablet landscape respects the minimum readable height', () {
      expect(heroHeightForViewport(const Size(1024, 600)), closeTo(408, 0.01));
    });
  });
}
