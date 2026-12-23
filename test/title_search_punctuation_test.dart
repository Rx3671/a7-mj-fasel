import 'package:fasel_plus/core/utils/title_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('titleSearchFallback punctuation', () {
    test('folds ASCII and full-width periods into word boundaries', () {
      expect(titleSearchFallback('Mr. Robot'), 'Mr Robot');
      expect(titleSearchFallback('Dr．Stone'), 'Dr Stone');
      expect(titleSearchFallback('S.W.A.T.'), 'S W A T');
    });

    test('folds mixed catalogue punctuation and whitespace', () {
      expect(titleSearchFallback('What.If?!'), 'What If');
      expect(titleSearchFallback('F1:The.Movie'), 'F1 The Movie');
      expect(titleSearchFallback('  A...B  '), 'A B');
    });

    test('keeps semantic plus signs and Unicode letters intact', () {
      expect(titleSearchFallback('A+B'), 'A+B');
      expect(titleSearchFallback('君の名は。'), '君の名は。');
    });

    test('keeps numbers and very short titles intact', () {
      expect(titleSearchFallback('1917'), '1917');
      expect(titleSearchFallback('F1'), 'F1');
      expect(titleSearchFallback('X'), 'X');
    });
  });
}
