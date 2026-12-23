import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/services/shooflive_packed_stream_extractor.dart';

void main() {
  const prefix =
      '<script>eval(function(p,a,c,k,e,d){while(c--)if(k[c])p=p.replace(new RegExp(c,"g"),k[c]);return p}(';

  test('decodes escaped slashes and suffix without executing JS', () {
    // The escaped quote is intentional fixture input for a JS string literal.
    final html =
        // ignore: unnecessary_string_escapes
        "$prefix'0(\\\'1\\\').2({3:[{4:\"5\"}]})',62,6,'jwplayer|vplayer|setup|sources|file|https:\\\\/\\\\/media.example\\\\/master.m3u8?sig=a%2Fb'.split('|'),0,{}))</script>";
    expect(ShooflivePackedStreamExtractor.parse(html), [
      'https://media.example/master.m3u8?sig=a%2Fb',
    ]);
  });

  test('uses case-sensitive radix-62 digits and a single token pass', () {
    final words = List<String>.filled(62, '');
    words[0] = 'file';
    words[1] = 'https://media.example/video.mp4?sig=a%2Fb';
    words[36] = 'file';
    words[61] = 'https://media.example/last.m3u8';
    // A and Z are radix-62 digits 36 and 61. Replacements are not decoded
    // again, even when a URL contains a token-like query component.
    final html =
        "$prefix'A:\"Z\";0:\"1\";',62,62,'${words.join('|')}'.split('|'),0,{}))</script>";
    expect(ShooflivePackedStreamExtractor.parse(html), [
      'https://media.example/last.m3u8',
      'https://media.example/video.mp4?sig=a%2Fb',
    ]);
  });

  test('rejects unsafe media and reports only fixed skip codes', () {
    final messages = <String>[];
    final html =
        "$prefix'0:\"1\";0:\"2\";',36,3,'file|http://internal.example/a.mp4|https://user:secret@media.example/b.mp4'.split('|'))</script>";
    expect(ShooflivePackedStreamExtractor.parse(html), isEmpty);
    expect(
      ShooflivePackedStreamExtractor.parse('x' * 100001, onSkip: messages.add),
      isEmpty,
    );
    expect(messages, ['input_too_large']);
  });
}
