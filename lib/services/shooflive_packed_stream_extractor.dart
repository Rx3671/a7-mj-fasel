/// Statically decodes the Dean Edwards packed JWPlayer configuration observed
/// on CDNPlus. This never executes remote JavaScript or follows its ad scripts.
class ShooflivePackedStreamExtractor {
  ShooflivePackedStreamExtractor._();

  static final _packed = RegExp(
    r'''eval\(function\(p,a,c,k,e,d\)\{[^<]{0,600}?\}\('((?:\\.|[^'\\])*)',(\d+),(\d+),'((?:\\.|[^'\\])*)'\.split\('\|'\)\)\)''',
    dotAll: true,
  );
  static final _file = RegExp(
    r'''\bfile\s*:\s*["'](https://[^"'\s<>]+\.(?:m3u8|mp4)(?:\?[^"'\s<>]*)?)["']''',
    caseSensitive: false,
  );

  /// Returns only literal media URLs in the unpacked setup. Query parameters
  /// remain untouched, including signed tokens; callers validate HTTPS again.
  static List<String> parse(String html) {
    if (html.length > 100000) return const [];
    final found = <String>{};
    var examined = 0;
    for (final match in _packed.allMatches(html)) {
      if (++examined > 2) break;
      final radix = int.tryParse(match.group(2) ?? '');
      final count = int.tryParse(match.group(3) ?? '');
      final payload = match.group(1);
      final dictionary = match.group(4)?.split('|');
      if (radix == null ||
          radix < 2 ||
          radix > 36 ||
          count == null ||
          count < 1 ||
          count > 512 ||
          payload == null ||
          payload.length > 12000 ||
          dictionary == null ||
          dictionary.length < count) {
        continue;
      }
      var unpacked = payload;
      for (var index = count - 1; index >= 0; index--) {
        final replacement = dictionary[index];
        if (replacement.isEmpty) continue;
        final token = _digits(index, radix);
        unpacked = unpacked.replaceAll(
          RegExp('\\b${RegExp.escape(token)}\\b'),
          replacement,
        );
      }
      for (final source in _file.allMatches(unpacked)) {
        found.add(source.group(1)!);
      }
    }
    return List.unmodifiable(found);
  }

  static String _digits(int value, int radix) {
    const alphabet = '0123456789abcdefghijklmnopqrstuvwxyz';
    var current = value;
    var result = '';
    do {
      result = alphabet[current % radix] + result;
      current ~/= radix;
    } while (current > 0);
    return result;
  }
}
