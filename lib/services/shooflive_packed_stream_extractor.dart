/// Statically decodes the bounded Dean Edwards packed JWPlayer configuration.
/// This never executes remote JavaScript or follows embedded advertisements.
class ShooflivePackedStreamExtractor {
  ShooflivePackedStreamExtractor._();

  static final _packed = RegExp(
    r'''eval\(function\(p,a,c,k,e,d\)\{[^<]{0,600}?\}\('((?:\\.|[^'\\])*)',\s*(\d+),\s*(\d+),\s*'((?:\\.|[^'\\])*)'\.split\('\|'\)(?:\s*,\s*0\s*,\s*\{\s*\})?\s*\)\s*\)''',
    dotAll: true,
  );
  static final _file = RegExp(
    r'''\bfile\s*:\s*["'](https:(?:\\/|/){2}[^"'\s<>]+?\.(?:m3u8|mp4)(?:\?[^"'\s<>]*)?)["']''',
    caseSensitive: false,
  );
  static final _token = RegExp(r'\b[0-9a-zA-Z]+\b');
  static const _digits =
      '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';

  /// Returns literal HTTPS media URLs, without requesting or logging them.
  /// [onSkip] receives only fixed diagnostic codes, never provider source data.
  static List<String> parse(
    String html, {
    void Function(String reason)? onSkip,
  }) {
    if (html.length > 100000) {
      onSkip?.call('input_too_large');
      return const [];
    }
    final found = <String>{};
    var examined = 0;
    for (final match in _packed.allMatches(html)) {
      if (++examined > 2) {
        onSkip?.call('too_many_packed_scripts');
        break;
      }
      final radix = int.tryParse(match.group(2) ?? '');
      final count = int.tryParse(match.group(3) ?? '');
      final payload = match.group(1);
      final dictionary = _unescape(match.group(4) ?? '').split('|');
      if (radix == null ||
          radix < 2 ||
          radix > 62 ||
          count == null ||
          count < 1 ||
          count > 512 ||
          payload == null ||
          payload.length > 12000 ||
          dictionary.length < count) {
        onSkip?.call('unsupported_packed_shape');
        continue;
      }
      // Dean Edwards' radix >36 uses 0-9, a-z, A-Z. Decode each token once:
      // repeated replaceAll would reinterpret replacement text as packed code.
      final unpacked = _unescape(payload).replaceAllMapped(_token, (word) {
        final index = _indexOf(word.group(0)!, radix);
        if (index == null || index >= count || dictionary[index].isEmpty) {
          return word.group(0)!;
        }
        return dictionary[index];
      });
      for (final source in _file.allMatches(unpacked)) {
        final url = source
            .group(1)!
            .replaceAll(r'\/', '/')
            .replaceAll('&amp;', '&');
        final uri = Uri.tryParse(url);
        if (uri != null &&
            uri.scheme == 'https' &&
            uri.userInfo.isEmpty &&
            uri.host.isNotEmpty &&
            (!uri.hasPort || uri.port == 443) &&
            (uri.path.toLowerCase().endsWith('.m3u8') ||
                uri.path.toLowerCase().endsWith('.mp4'))) {
          found.add(url);
        }
      }
    }
    return List.unmodifiable(found);
  }

  static int? _indexOf(String word, int radix) {
    var value = 0;
    for (final char in word.split('')) {
      final digit = _digits.indexOf(char);
      if (digit < 0 || digit >= radix) return null;
      value = value * radix + digit;
      if (value >= 512) return null;
    }
    return value;
  }

  /// Decode only the literal JS string escapes needed before unpacking.
  static String _unescape(String source) {
    final result = StringBuffer();
    for (var i = 0; i < source.length; i++) {
      if (source[i] != r'\' || i + 1 >= source.length) {
        result.write(source[i]);
        continue;
      }
      final next = source[++i];
      if (next == 'x' && i + 2 < source.length) {
        final code = int.tryParse(source.substring(i + 1, i + 3), radix: 16);
        if (code != null) {
          result.writeCharCode(code);
          i += 2;
          continue;
        }
      }
      if (next == 'u' && i + 4 < source.length) {
        final code = int.tryParse(source.substring(i + 1, i + 5), radix: 16);
        if (code != null) {
          result.writeCharCode(code);
          i += 4;
          continue;
        }
      }
      switch (next) {
        case 'n':
          result.write('\n');
        case 'r':
          result.write('\r');
        case 't':
          result.write('\t');
        default:
          result.write(next);
      }
    }
    return result.toString();
  }
}
