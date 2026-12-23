import 'package:fasel_plus/core/utils/title_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('titleSearchFallback punctuation', () {
    test('treats full stops as separators while preserving plus semantics', () {
      expect(titleSearchFallback('Mr. Robot'), 'Mr Robot');
      expect(titleSearchFallback('St. Denis'), 'St Denis');
      expect(titleSearchFallback('A+B'), 'A+B');
      expect(titleSearchFallback('A+B'), isNot(titleSearchFallback('A B')));
    });

    test(
      'normalizes punctuation variants without altering Unicode letters',
      () {
        expect(titleSearchFallback('What-If?!'), 'What If');
        expect(titleSearchFallback('君の名は'), '君の名は');
      },
    );
  });
}
