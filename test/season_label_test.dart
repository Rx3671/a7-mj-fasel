import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('rtlLabelOrder', () {
    test('reads a compound ordinal in written order', () {
      // The written pair order is what the chain marker below relies on.
      expect(MirrorStreamService.rtlLabelOrder('موسم الحادي عشر'), [1, 11]);
      expect(MirrorStreamService.rtlLabelOrder('موسم الثاني عشر'), [2, 11]);
    });

    test('reads a plain number and a lone ordinal', () {
      expect(MirrorStreamService.rtlLabelOrder('موسم 6'), [6]);
      expect(MirrorStreamService.rtlLabelOrder('موسم السادس'), [6]);
      expect(MirrorStreamService.rtlLabelOrder('موسم الأول'), [1]);
    });

    test('null when the label carries no number', () {
      expect(MirrorStreamService.rtlLabelOrder('موسم'), isNull);
      expect(MirrorStreamService.rtlLabelOrder(''), isNull);
    });
  });

  group('seasonNumberForLabel', () {
    test('never falls back to list position for a known word', () {
      expect(MirrorStreamService.seasonNumberForLabel('موسم الثاني', 0), 2);
      expect(MirrorStreamService.seasonNumberForLabel('موسم الأول', 5), 1);
    });

    test('unknown label never invents a season from list position', () {
      expect(MirrorStreamService.seasonNumberForLabel('موسم', 2), 0);
    });
  });
}
