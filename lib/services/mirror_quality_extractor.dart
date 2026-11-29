import 'dart:convert';

/// Extracts the quality buttons (`auto`/`1080p`/`720p`/`360p`) from a mirror
/// `/video_player` page.
///
/// The mirror ships the buttons in different shapes depending on the player
/// build that served the page:
///
/// 1. **Plain markup** — `<button class="hd_btn" data-url="…">1080p</button>`
///    rendered server-side.
/// 2. **Literal URLs** — absolute `.m3u8` URLs embedded in the page scripts.
/// 3. **Obfuscated JWPlayer assembly** — the `javascript-obfuscator` build that
///    decodes a base64 string table and `document.write`s the buttons. [parse]
///    constant-folds that assembly back into markup (see [_Deobfuscator]).
///
/// Always returns `{label: url}` ordered `auto` first, then descending height.
class MirrorQualityExtractor {
  MirrorQualityExtractor._();

  static final RegExp _buttonRegex = RegExp(
    r'''<button\b[^>]*>[\s\S]{0,80}?</button>''',
    caseSensitive: false,
  );
  static final RegExp _dataUrlRegex = RegExp(
    r'''data-url\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _m3u8Regex = RegExp(
    r'''https?://[^"'\s<>\\]+?\.m3u8[^"'\s<>\\]*''',
    caseSensitive: false,
  );
  static final RegExp _inlineScriptRegex = RegExp(
    r'''<script\b([^>]*)>([\s\S]*?)</script>''',
    caseSensitive: false,
  );

  /// Last failure reason of [parse], for logging when a page shape changes.
  static String? lastDiagnostic;

  /// Parses a player page into `{label: absolute stream url}`.
  static Map<String, String> parse(String html) {
    lastDiagnostic = null;

    final buttons = _parseButtons(html);
    if (buttons.isNotEmpty) return _order(buttons);

    final literal = _parseLiteralUrls(html);
    if (literal.isNotEmpty) return _order(literal);

    final reasons = <String>[];
    for (final script in _inlineScripts(html)) {
      if (script.length < 200) continue;
      try {
        final markup = _Deobfuscator(script).buildMarkup();
        if (markup.isEmpty) {
          reasons.add('empty fold (${script.length} bytes)');
          continue;
        }
        final parsed = _parseFoldMarkup(markup);
        if (parsed.isNotEmpty) return _order(parsed);
        reasons.add('folded markup without data-url');
      } catch (e) {
        // A different obfuscation build — keep trying the remaining scripts.
        reasons.add(e.toString());
      }
    }
    if (reasons.isNotEmpty) lastDiagnostic = reasons.join(' | ');
    return const {};
  }

  // ── Shape 1: server-rendered buttons ────────────────────────────────────────

  static Map<String, String> _parseButtons(String html) {
    final result = <String, String>{};
    for (final button in _buttonRegex.allMatches(html)) {
      final tag = button.group(0)!;
      if (!tag.contains('hd_btn')) continue;
      final url = _dataUrlRegex.firstMatch(tag)?.group(1);
      if (url == null || url.isEmpty) continue;

      final label = _cleanLabel(tag.replaceAll(RegExp(r'<[^>]*>'), ' '));
      if (label.isEmpty) continue;
      result[label] = _normalizeUrl(url);
    }
    return result;
  }

  // ── Shape 2: literal absolute URLs in scripts ───────────────────────────────

  static Map<String, String> _parseLiteralUrls(String html) {
    final result = <String, String>{};
    final usedLabels = <String>{};

    for (final match in _m3u8Regex.allMatches(html)) {
      final url = _normalizeUrl(match.group(0)!);
      final label = _labelForUrl(url, usedLabels);
      if (label == null) continue;
      usedLabels.add(label);
      result[label] = url;
    }
    return result;
  }

  // ── Shape 3: folded obfuscated markup ───────────────────────────────────────

  static final RegExp _foldedButtonRegex = RegExp(
    r'''data-url\s*=\s*"([^"]+)"[^>]*>([^<]*)<''',
  );

  static Map<String, String> _parseFoldMarkup(String markup) {
    final result = <String, String>{};
    for (final match in _foldedButtonRegex.allMatches(markup)) {
      final url = _normalizeUrl(match.group(1)!);
      final label = match.group(2)!.trim();
      if (url.isEmpty || label.isEmpty) continue;
      result[label] = url;
    }
    return result;
  }

  static List<String> _inlineScripts(String html) {
    final scripts = <String>[];
    for (final match in _inlineScriptRegex.allMatches(html)) {
      final attrs = match.group(1) ?? '';
      if (RegExp(r'''\bsrc\s*=''', caseSensitive: false).hasMatch(attrs)) {
        continue;
      }
      scripts.add(match.group(2) ?? '');
    }
    return scripts;
  }

  // ── Shared helpers ──────────────────────────────────────────────────────────

  static String _cleanLabel(String raw) => raw
      .replaceAll('&nbsp;', ' ')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim();

  static String _normalizeUrl(String url) =>
      url.replaceAll(r'\/', '/').replaceAll('&amp;', '&').trim();

  /// Derives a `1080p`-style label from a CDN filename such as
  /// `160_hd1080b_playlist.m3u8` / `140_sd360b_playlist.m3u8`.
  static String? _labelForUrl(String url, Set<String> used) {
    if (url.contains('master.m3u8')) return 'auto';

    final height = RegExp(
      r'''_(?:hd|sd|fullhd|uhd)(\d{3,4})b?_''',
      caseSensitive: false,
    ).firstMatch(url)?.group(1);
    if (height != null) {
      final label = '${height}p';
      return used.contains(label) ? null : label;
    }

    final any = RegExp(r'(\d{3,4})p').firstMatch(url)?.group(1);
    if (any != null) {
      final label = '${any}p';
      return used.contains(label) ? null : label;
    }
    return null;
  }

  /// `auto` first, then descending resolution, then the rest in page order.
  static Map<String, String> _order(Map<String, String> qualities) {
    if (qualities.isEmpty) return const {};
    int heightOf(String label) {
      final match = RegExp(r'(\d{3,4})').firstMatch(label);
      return int.tryParse(match?.group(1) ?? '') ?? -1;
    }

    final entries = qualities.entries.toList()
      ..sort((a, b) {
        final aAuto = a.key.toLowerCase() == 'auto' || a.key == 'تلقائي';
        final bAuto = b.key.toLowerCase() == 'auto' || b.key == 'تلقائي';
        if (aAuto != bAuto) return aAuto ? -1 : 1;
        return heightOf(b.key).compareTo(heightOf(a.key));
      });
    return {for (final entry in entries) entry.key: entry.value};
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Obfuscated player assembly
// ══════════════════════════════════════════════════════════════════════════════

/// Port of the folding logic that turns
///
/// ```js
/// (function(a,b){ … hash-loop rotating a string array … }(arrayFn, target));
/// …
/// document[prop]('<button\x20cl' + w(0x41,0x2,0x3,0x4) + 'ass=\x22hd_btn' + …);
/// ```
///
/// back into the `<button …>` markup, without executing any JavaScript.
///
/// The obfuscator's primitives:
/// * a string array literal inside a getter function,
/// * a decoder that maps an obfuscated index to a slot: `slot = arg + delta - base`,
/// * wrapper functions per call site that only forward two of their arguments,
/// * a self-defending IIFE that rotates the array until a numeric hash of a few
///   decoded slots equals a hard-coded target.
class _Deobfuscator {
  _Deobfuscator(this.script);

  final String script;

  static const String _alphabet =
      'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+/=';

  late final _StringArray _array;
  late final double _base;
  late final Map<String, _Wrapper> _wrappers;
  int? _rotation;

  /// One concatenation term: a string literal or a wrapper call.
  static const String _termPattern =
      r"""(?:'(?:[^'\\]|\\.)*'|_0x[0-9a-f]+\s*\([^)]*\))""";

  static final RegExp _dataUrlCheck = RegExp(r'data-url\s*=');
  static final RegExp _firstUrlRegex = RegExp(r'data-url\s*=\s*"([^"]+)"');
  static final RegExp _shapeRegex = RegExp(
    r'data-url\s*=\s*"https:\/\/[^"]+\.m3u8"[\s\S]*<\/button>',
  );

  /// Folds every `'<button …' + …` chain into markup.
  ///
  /// The chain shape is used instead of searching for a literal `<button`: in
  /// some player builds the leading tag text is itself produced by a decoder
  /// call, so only the concatenation structure is stable.
  String buildMarkup() {
    _array = _parseStringArray();
    _base = _parseDecoderBase();
    _wrappers = _parseWrappers();

    _rotation = _findRotation() ?? _findRotationByShape();
    if (_rotation == null) {
      throw const FormatException('rotation not resolved');
    }
    return _foldChains(_rotation!);
  }

  /// Collects and folds every concatenation chain that yields button markup.
  String _foldChains(int rotation) {
    final chunks = <String>[];
    final urls = <String>{};

    for (final match in _allChains()) {
      String folded;
      try {
        folded = _fold(match.group(0)!, rotation);
      } catch (_) {
        continue;
      }
      if (!_dataUrlCheck.hasMatch(folded)) continue;
      // Several overlapping chains can fold to the same button markup.
      final firstUrl = _firstUrlRegex.firstMatch(folded)?.group(1);
      if (firstUrl == null || !urls.add(firstUrl)) continue;
      chunks.add(folded);
    }
    return chunks.join();
  }

  static final RegExp _chainRegex = RegExp(
    '(?:$_termPattern)(?:\\s*\\+\\s*(?:$_termPattern))+',
  );
  List<RegExpMatch>? _chains;

  /// Concatenation chains in the script, computed once per page
  /// (the regex scan was previously repeated for every candidate rotation).
  List<RegExpMatch> _allChains() => _chains ??= _chainRegex
      .allMatches(script)
      .toList(growable: false);

  // ── 2a: string array ────────────────────────────────────────────────────────

  _StringArray _parseStringArray() {
    final candidates = <_StringArray>[];
    final regex = RegExp(
      r'''function\s+(_0x[0-9a-f]+)\s*\(\s*\)\s*\{\s*var\s+(_0x[0-9a-f]+)\s*=\s*\[([\s\S]{200,}?)\];''',
      caseSensitive: false,
    );
    for (final match in regex.allMatches(script)) {
      final items = RegExp(r'''[']((?:[^'\\]|\\.)*)[']''')
          .allMatches(match.group(3)!)
          .map((m) => m.group(1)!)
          .toList();
      if (items.length > 8) {
        candidates.add(
          _StringArray(fnName: match.group(1)!, items: items),
        );
      }
    }
    if (candidates.isEmpty) {
      throw const FormatException('string array not found');
    }
    candidates.sort((a, b) => b.items.length.compareTo(a.items.length));
    return candidates.first;
  }

  // ── 2b: decoder base ────────────────────────────────────────────────────────

  double _parseDecoderBase() {
    final match = RegExp(
      r'''(_0x[0-9a-f]+)\s*=\s*\1\s*-\s*\(([^)]*)\)''',
    ).firstMatch(script);
    if (match == null) throw const FormatException('decoder base not found');
    return _evalArith(match.group(2)!);
  }

  // ── 2c: wrapper functions ───────────────────────────────────────────────────

  Map<String, _Wrapper> _parseWrappers() {
    final wrappers = <String, _Wrapper>{};
    final regex = RegExp(
      r'''function\s+(_0x[0-9a-f]+)\s*\(([^)]*)\)\s*\{\s*return\s+(_0x[0-9a-f]+)\s*\(([^,]+),([^)]*)\)\s*;\s*\}''',
    );
    for (final match in regex.allMatches(script)) {
      final name = match.group(1)!;
      final params =
          match.group(2)!.split(',').map((e) => e.trim()).toList();
      final firstArg = match.group(4)!.trim();

      var idxParam = -1;
      String? deltaExpr;
      for (var i = 0; i < params.length; i++) {
        final param = params[i];
        if (param.isEmpty) continue;
        if (firstArg.indexOf(param) == 0) {
          idxParam = i;
          deltaExpr = firstArg.substring(param.length);
          break;
        }
      }
      if (idxParam == -1) continue;
      wrappers[name] = _Wrapper(
        idxParam: idxParam,
        delta: (deltaExpr == null || deltaExpr.isEmpty)
            ? 0
            : _evalArith(deltaExpr),
      );
    }
    if (wrappers.isEmpty) {
      throw const FormatException('wrapper functions not found');
    }
    return wrappers;
  }

  // ── 2d: array rotation ──────────────────────────────────────────────────────

  int? _findRotation() {
    try {
      return _findRotationFromHash();
    } on FormatException {
      return null;
    }
  }

  /// Fallback when the hash IIFE cannot be parsed: try every rotation and keep
  /// the one whose folded chains are a well-formed set of quality buttons.
  int? _findRotationByShape() {
    // Folding every chain for every candidate rotation was O(slots × script)
    // and froze the frame for seconds on large builds. Only the longest chains
    // can carry button markup, and the whole search now has a hard budget.
    final chains = [..._allChains()]
      ..sort((a, b) => b.group(0)!.length.compareTo(a.group(0)!.length));
    if (chains.isEmpty) return null;
    final candidates = chains.take(6).toList();

    final budget = Stopwatch()..start();
    final slots = _array.items.length;
    final maxProbe = slots < 512 ? slots : 512;

    for (var k = 0; k < maxProbe; k++) {
      for (final chain in candidates) {
        try {
          final folded = _fold(chain.group(0)!, k);
          if (_shapeRegex.hasMatch(folded)) return k;
        } on FormatException {
          continue;
        }
      }
      if (budget.elapsedMilliseconds > 250) return null;
    }
    return null;
  }

  int _findRotationFromHash() {
    final n = _array.items.length;
    final iifeRegex = RegExp(
      r'''\(function\(_0x[0-9a-f]+,_0x[0-9a-f]+\)\{([\s\S]*?)\}\(''' +
          RegExp.escape(_array.fnName) +
          r''',([^)]*)\)\)''',
    );
    final iife = iifeRegex.firstMatch(script);
    if (iife == null) throw const FormatException('rotation IIFE not found');

    final body = iife.group(1)!;
    final target = _evalArith(iife.group(2)!);

    final terms = <_Term>[];
    final termRegex =
        RegExp(r'''parseInt\(\s*(_0x[0-9a-f]+)\s*\(([^)]*)\)\s*\)''');
    for (final match in termRegex.allMatches(body)) {
      final wrapper = _wrappers[match.group(1)!];
      if (wrapper == null) continue;
      final args = match.group(2)!.split(',').map(_parseNum).toList();
      if (wrapper.idxParam >= args.length) continue;
      terms.add(
        _Term(
          raw: match.group(0)!,
          slot: args[wrapper.idxParam].toInt() + wrapper.delta.toInt() - _base.toInt(),
        ),
      );
    }
    if (terms.isEmpty) throw const FormatException('hash terms not found');

    final hashStart = RegExp(
      r'''\bvar\s+(_0x[0-9a-f]+)\s*=\s*(?=[(\-]*parseInt\()''',
    ).firstMatch(body);
    final hashEnd = body.indexOf(';if(');
    if (hashStart == null || hashEnd < 0) {
      throw const FormatException('hash expression not found');
    }
    var hashExpr = body.substring(hashStart.end, hashEnd);
    if (!hashExpr.contains('parseInt(')) {
      throw const FormatException('hash expression has no terms');
    }

    for (var k = 0; k < n; k++) {
      var expr = hashExpr;
      var bad = false;
      for (final term in terms) {
        final decoded = _decodeSlot(term.slot, k);
        final numeric = _parseInt10(decoded);
        if (numeric == null) {
          bad = true;
          break;
        }
        expr = expr.replaceAll(term.raw, numeric.toString());
      }
      if (bad) continue;
      double value;
      try {
        value = _evalArith(expr);
      } on FormatException {
        continue;
      }
      if (value == target) return k;
    }
    throw const FormatException('rotation not found');
  }

  // ── 2e: constant folding ────────────────────────────────────────────────────

  String _fold(String expression, int rotation) {
    final alternatives = _wrappers.keys.map(RegExp.escape).join('|');
    final callRegex = RegExp('($alternatives)' r'\s*\(([^)]*)\)');
    final out = StringBuffer();
    var i = 0;

    while (i < expression.length) {
      final char = expression[i];
      if (char == "'" || char == '"') {
        final quote = char;
        var j = i + 1;
        while (j < expression.length) {
          if (expression[j] == r'\') {
            j += 2;
            continue;
          }
          if (expression[j] == quote) break;
          j++;
        }
        out.write(_unescapeJs(expression.substring(i + 1, j)));
        i = j + 1;
        continue;
      }

      final call = callRegex.matchAsPrefix(expression, i);
      if (call != null) {
        final wrapper = _wrappers[call.group(1)!]!;
        final args = call.group(2)!.split(',').map(_parseNum).toList();
        if (wrapper.idxParam >= args.length) {
          i++;
          continue;
        }
        final slot =
            args[wrapper.idxParam].toInt() + wrapper.delta.toInt() - _base.toInt();
        out.write(_decodeSlot(slot, rotation));
        i = call.end;
        continue;
      }
      i++;
    }
    return out.toString();
  }

  String _decodeSlot(int slot, int rotation) {
    final n = _array.items.length;
    final index = (((slot % n) + n) % n + rotation) % n;
    if (index < 0 || index >= _array.items.length) {
      throw const FormatException('string-array slot out of range');
    }
    return _decodeString(_array.items[index]);
  }

  // ── primitives ──────────────────────────────────────────────────────────────

  /// The obfuscator's base64 variant over [_alphabet], decoded as UTF-8.
  static String _decodeString(String encoded) {
    final bytes = <int>[];
    var buffer = 0;
    var bits = 0;
    for (final char in encoded.split('')) {
      final value = _alphabet.indexOf(char);
      if (value == -1 || char == '=') continue;
      buffer = (buffer << 6) | value;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        bytes.add((buffer >> bits) & 0xff);
      }
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// JS `parseInt(x, 10)`: leading sign + digits, ignores the rest.
  static int? _parseInt10(String value) {
    final match = RegExp(r'^[+-]?\d+').firstMatch(value.trim());
    if (match == null) return null;
    return int.tryParse(match.group(0)!);
  }

  static double _parseNum(String raw) {
    final text = raw.trim();
    final negative = text.startsWith('-');
    final body = negative ? text.substring(1) : text;
    final value = body.toLowerCase().startsWith('0x')
        ? int.tryParse(body.substring(2), radix: 16)
        : int.tryParse(body);
    if (value == null) {
      throw FormatException('bad number literal: $raw');
    }
    return negative ? -value.toDouble() : value.toDouble();
  }

  static double _evalArith(String expr) {
    final clean = expr
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('--', '+');
    if (!RegExp(r'^[0-9a-fA-Fx+\-*/()]+$').hasMatch(clean)) {
      throw FormatException('unsafe arithmetic: $expr');
    }
    return _Arith(clean).parse();
  }

  /// Undo JS string-literal escapes (`\xNN`, `\uNNNN`, `\n`, `\'`, …).
  static String _unescapeJs(String value) {
    var out = value;
    out = out.replaceAllMapped(
      RegExp(r'\\x([0-9a-fA-F]{2})'),
      (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
    );
    out = out.replaceAllMapped(
      RegExp(r'\\u([0-9a-fA-F]{4})'),
      (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
    );
    out = out
        .replaceAll(r'\n', '\n')
        .replaceAll('\r', '\r')
        .replaceAll(r'\t', '\t');
    out = out.replaceAllMapped(
      RegExp(r'''\\(['"\\/])'''),
      (m) => m.group(1)!,
    );
    return out;
  }
}

class _StringArray {
  final String fnName;
  final List<String> items;

  const _StringArray({required this.fnName, required this.items});
}

class _Wrapper {
  final int idxParam;
  final double delta;

  const _Wrapper({required this.idxParam, required this.delta});
}

class _Term {
  final String raw;
  final int slot;

  const _Term({required this.raw, required this.slot});
}

/// Minimal recursive-descent evaluator for the literal arithmetic inside the
/// obfuscated hash expression (hex/dec numbers, `+ - * /`, parentheses, unary
/// minus). Mirrors JS number semantics (all doubles).
class _Arith {
  _Arith(this.source);

  final String source;
  int pos = 0;

  double parse() {
    final value = _expression();
    if (pos != source.length) {
      throw FormatException('trailing input: ${source.substring(pos)}');
    }
    return value;
  }

  double _expression() {
    var value = _term();
    while (pos < source.length &&
        (source[pos] == '+' || source[pos] == '-')) {
      final op = source[pos++];
      final right = _term();
      value = op == '+' ? value + right : value - right;
    }
    return value;
  }

  double _term() {
    var value = _unary();
    while (pos < source.length &&
        (source[pos] == '*' || source[pos] == '/')) {
      final op = source[pos++];
      final right = _unary();
      value = op == '*' ? value * right : value / right;
    }
    return value;
  }

  double _unary() {
    if (pos < source.length && source[pos] == '-') {
      pos++;
      return -_unary();
    }
    if (pos < source.length && source[pos] == '+') {
      pos++;
      return _unary();
    }
    return _atom();
  }

  double _atom() {
    if (pos < source.length && source[pos] == '(') {
      pos++;
      final value = _expression();
      if (pos >= source.length || source[pos] != ')') {
        throw const FormatException('missing )');
      }
      pos++;
      return value;
    }

    if (source.startsWith('0x', pos)) {
      pos += 2;
      final start = pos;
      while (pos < source.length && _isHex(source[pos])) {
        pos++;
      }
      if (pos == start) throw const FormatException('bad hex literal');
      return int.parse(source.substring(start, pos), radix: 16).toDouble();
    }

    final start = pos;
    while (pos < source.length && _isDigit(source[pos])) {
      pos++;
    }
    if (pos == start) {
      throw FormatException('bad literal at $pos in $source');
    }
    return double.parse(source.substring(start, pos));
  }

  static bool _isDigit(String c) => c.codeUnitAt(0) >= 0x30 && c.codeUnitAt(0) <= 0x39;

  static bool _isHex(String c) {
    final code = c.codeUnitAt(0);
    return (code >= 0x30 && code <= 0x39) ||
        (code >= 0x61 && code <= 0x66) ||
        (code >= 0x41 && code <= 0x46);
  }
}
