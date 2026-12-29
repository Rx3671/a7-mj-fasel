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
    r'''<button\b[^>]*>[\s\S]{0,500}?</button>''',
    caseSensitive: false,
  );
  static final RegExp _dataUrlRegex = RegExp(
    r'''data-url\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _m3u8Regex = RegExp(
    r'''(?:https?:)?//[^"'\s<>\\]+?\.m3u8[^"'\s<>\\]*|(?:\.\.?/|/)[^"'\s<>\\]+?\.m3u8[^"'\s<>\\]*''',
    caseSensitive: false,
  );
  static final RegExp _inlineScriptRegex = RegExp(
    r'''<script\b([^>]*)>([\s\S]*?)</script>''',
    caseSensitive: false,
  );

  /// Parses a player page into ordered qualities and an optional diagnostic.
  static MirrorQualityResult parse(String html, {Uri? baseUrl}) {
    final extraction = _extract(html);
    final qualities = <String, String>{};
    for (final entry in extraction.qualities.entries) {
      final resolved = _resolveUrl(entry.value, baseUrl);
      if (resolved != null) qualities.putIfAbsent(entry.key, () => resolved);
    }
    return MirrorQualityResult(
      qualities: _order(qualities),
      diagnostic: extraction.diagnostic,
    );
  }

  static MirrorQualityResult _extract(String html) {
    final qualities = <String, String>{};
    _mergeFirst(qualities, _parseButtons(html));
    _mergeFirst(qualities, _parseLiteralUrls(html));
    // A full set is already available from the cheap parsers; avoid running the
    // CPU-heavy deobfuscator on pages whose qualities are complete.
    if (qualities.length >= 4) {
      return MirrorQualityResult(qualities: _order(qualities));
    }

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
        if (parsed.isNotEmpty) {
          _mergeFirst(qualities, parsed);
        } else {
          reasons.add('folded markup without data-url');
        }
      } catch (e) {
        // A different obfuscation build — keep trying the remaining scripts.
        reasons.add(e.toString());
      }
    }
    return MirrorQualityResult(
      qualities: _order(qualities),
      diagnostic: reasons.isEmpty ? null : reasons.join(' | '),
    );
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
      result.putIfAbsent(label, () => _normalizeUrl(url));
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
      result.putIfAbsent(label, () => url);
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
      result.putIfAbsent(label, () => url);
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

  static String _cleanLabel(String raw) =>
      raw.replaceAll('&nbsp;', ' ').replaceAll(RegExp(r'\s{2,}'), ' ').trim();

  static String _normalizeUrl(String url) =>
      url.replaceAll(r'\/', '/').replaceAll('&amp;', '&').trim();

  static void _mergeFirst(
    Map<String, String> target,
    Map<String, String> source,
  ) {
    for (final entry in source.entries) {
      target.putIfAbsent(entry.key, () => entry.value);
    }
  }

  static String? _resolveUrl(String raw, Uri? baseUrl) {
    final normalized = _normalizeUrl(raw);
    final parsed = Uri.tryParse(normalized);
    if (parsed == null) return null;
    final resolved = parsed.hasScheme
        ? parsed
        : baseUrl == null
        ? parsed
        : baseUrl.resolveUri(parsed);
    if (!resolved.hasScheme) return null;
    if (resolved.scheme != 'http' && resolved.scheme != 'https') return null;
    if (resolved.host.isEmpty ||
        !resolved.path.toLowerCase().contains('.m3u8')) {
      return null;
    }
    return resolved.toString();
  }

  /// Derives a `1080p`-style label from a CDN filename such as
  /// `160_hd1080b_playlist.m3u8` / `140_sd360b_playlist.m3u8`.
  static String? _labelForUrl(String url, Set<String> used) {
    if (url.contains('master.m3u8')) {
      return used.contains('auto') ? null : 'auto';
    }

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
    // A valid HLS URL with an unfamiliar filename is still playable. Preserve
    // every such playlist rather than silently dropping it on label collision.
    if (!used.contains('auto')) return 'auto';
    var index = 1;
    while (used.contains('unknown-$index')) {
      index++;
    }
    return 'unknown-$index';
  }

  /// `auto` first, then descending resolution, then the rest in page order.
  static Map<String, String> _order(Map<String, String> qualities) {
    if (qualities.isEmpty) return const {};
    int heightOf(String label) {
      final match = RegExp(r'(\d{3,4})').firstMatch(label);
      return int.tryParse(match?.group(1) ?? '') ?? -1;
    }

    final entries = qualities.entries.toList();
    final originalOrder = {
      for (var index = 0; index < entries.length; index++)
        entries[index].key: index,
    };
    entries.sort((a, b) {
      final aAuto = a.key.toLowerCase() == 'auto' || a.key == 'تلقائي';
      final bAuto = b.key.toLowerCase() == 'auto' || b.key == 'تلقائي';
      if (aAuto != bAuto) return aAuto ? -1 : 1;
      final byHeight = heightOf(b.key).compareTo(heightOf(a.key));
      return byHeight != 0
          ? byHeight
          : originalOrder[a.key]!.compareTo(originalOrder[b.key]!);
    });
    return {for (final entry in entries) entry.key: entry.value};
  }
}

/// Immutable output of one extraction attempt.
class MirrorQualityResult {
  MirrorQualityResult({required Map<String, String> qualities, this.diagnostic})
    : qualities = Map.unmodifiable(qualities);

  final Map<String, String> qualities;
  final String? diagnostic;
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
  late final String _decoder;
  late final bool _rc4;
  late final bool _encoded;
  late final RegExp _callRegex = RegExp(
    r'(?<![\w$])('
    '${_wrappers.keys.map(RegExp.escape).join('|')}'
    r')\s*\('
    '($_args)'
    r'\)',
  );
  int? _rotation;

  /// One concatenation term: a string literal or a wrapper call.
  static const String _string = r"""'(?:[^'\\]|\\.)*'""";

  /// Call arguments; RC4 keys may contain `,` or `)` inside quotes.
  static const String _args = "(?:$_string|[^'()])*";
  static const String _termPattern =
      "(?:$_string|_0x[0-9a-f]+\\s*\\($_args\\))";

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

    _rotation = _findRotation();
    var markup = _rotation == null ? '' : _foldChains(_rotation!);
    // A syntactically valid hash rotation can still be wrong when a page packs
    // multiple string tables. Validate output before trusting it.
    if (!_shapeRegex.hasMatch(markup)) {
      _rotation = _findRotationByShape();
      markup = _rotation == null ? '' : _foldChains(_rotation!);
    }
    if (_rotation == null || !_shapeRegex.hasMatch(markup)) {
      throw FormatException(
        'no valid folded HLS button shape (chains=${_allChains().length})',
      );
    }
    return markup;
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
  List<RegExpMatch> _allChains() =>
      _chains ??= _chainRegex.allMatches(script).toList(growable: false);

  // ── 2a: string array ────────────────────────────────────────────────────────

  _StringArray _parseStringArray() {
    final candidates = <_StringArray>[];
    final regex = RegExp(
      r'''function\s+(_0x[0-9a-f]+)\s*\(\s*\)\s*\{\s*var\s+(_0x[0-9a-f]+)\s*=\s*\[([\s\S]{200,}?)\];''',
      caseSensitive: false,
    );
    for (final match in regex.allMatches(script)) {
      final items = RegExp(
        r'''[']((?:[^'\\]|\\.)*)[']''',
      ).allMatches(match.group(3)!).map((m) => m.group(1)!).toList();
      if (items.length > 8) {
        candidates.add(_StringArray(fnName: match.group(1)!, items: items));
      }
    }
    if (candidates.isEmpty) {
      throw const FormatException('string array not found');
    }
    candidates.sort((a, b) => b.items.length.compareTo(a.items.length));
    return candidates.first;
  }

  // ── 2b: decoder ─────────────────────────────────────────────────────────────

  double _parseDecoderBase() {
    final match = RegExp(
      r'(?:function\s+(_0x[0-9a-f]+)|(_0x[0-9a-f]+)\s*=\s*function)\s*'
      r'\(\s*(_0x[0-9a-f]+)[^)]*\)\s*\{\s*\3\s*=\s*\3\s*-\s*([^;]+);',
    ).firstMatch(script);
    if (match == null) throw const FormatException('decoder base not found');
    _decoder = (match.group(1) ?? match.group(2))!;
    _rc4 =
        RegExp(r'%\s*(?:0x100|256)\b').hasMatch(script) ||
        RegExp(r"charCodeAt\([^)]*\)\s*\^").hasMatch(script);
    // `stringArrayEncoding: []` builds store plain strings, with no alphabet.
    _encoded = script.contains('abcdefghijklmnopqrstuvwxyzABCDEF');
    return _evalArith(match.group(4)!);
  }

  // ── 2c: wrappers, chained wrappers and aliases ──────────────────────────────

  Map<String, _Wrapper> _parseWrappers() {
    final wrappers = <String, _Wrapper>{
      _decoder: const _Wrapper(idxParam: 0, delta: 0, keyParam: 1),
    };
    final functions = RegExp(
      r'function\s+(_0x[0-9a-f]+)\s*\(([^)]*)\)\s*\{\s*return\s+'
      r'(_0x[0-9a-f]+)\s*\(([^)]*)\)\s*;?\s*\}',
    ).allMatches(script).toList();
    final aliases = RegExp(
      r'(?:\b(?:var|let|const)\s+|,)\s*(_0x[0-9a-f]+)\s*=\s*(_0x[0-9a-f]+)\b(?=\s*[,;])',
    ).allMatches(script).toList();
    final paramRegex = RegExp(r'^(_0x[0-9a-f]+)(.*)$');

    // Resolve outwards from the decoder, adding up the offsets on the way.
    var changed = true;
    while (changed) {
      changed = false;
      for (final m in aliases) {
        final target = wrappers[m.group(2)!];
        if (target != null && !wrappers.containsKey(m.group(1)!)) {
          wrappers[m.group(1)!] = target;
          changed = true;
        }
      }
      for (final m in functions) {
        final callee = wrappers[m.group(3)!];
        if (callee == null || wrappers.containsKey(m.group(1)!)) continue;
        final params = m.group(2)!.split(',').map((e) => e.trim()).toList();
        final args = m.group(4)!.split(',').map((e) => e.trim()).toList();
        if (callee.idxParam >= args.length) continue;
        final index = paramRegex.firstMatch(args[callee.idxParam]);
        if (index == null) continue;
        final idxParam = params.indexOf(index.group(1)!);
        if (idxParam == -1) continue;
        final rest = index.group(2)!.trim();
        final keyParam = callee.keyParam < args.length
            ? params.indexOf(args[callee.keyParam])
            : -1;
        wrappers[m.group(1)!] = _Wrapper(
          idxParam: idxParam,
          delta: callee.delta + (rest.isEmpty ? 0 : _evalArith(rest)),
          keyParam: keyParam < 0 ? 99 : keyParam,
        );
        changed = true;
      }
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
    // `}(arrayFn, target)` may be followed by `)`, `,` or `;`, and the target
    // may itself contain parentheses, so balance them by hand.
    final tail = RegExp(
      r'\}\s*\(\s*' + RegExp.escape(_array.fnName) + r'\s*,',
    ).firstMatch(script);
    if (tail == null) throw const FormatException('rotation IIFE not found');
    var end = tail.end;
    for (var depth = 0; end < script.length; end++) {
      if (script[end] == '(') depth++;
      if (script[end] == ')') {
        if (depth == 0) break;
        depth--;
      }
    }
    final target = _evalArith(script.substring(tail.end, end));
    final heads = RegExp(
      r'function\s*\(_0x[0-9a-f]+,\s*_0x[0-9a-f]+\)\s*\{',
    ).allMatches(script.substring(0, tail.start));
    if (heads.isEmpty) throw const FormatException('rotation IIFE not found');
    final body = script.substring(heads.last.end, tail.start);

    final terms = <_Term>[];
    final termRegex = RegExp(
      r'parseInt\(\s*(_0x[0-9a-f]+)\s*\((' + _args + r')\)\s*\)',
    );
    for (final match in termRegex.allMatches(body)) {
      final wrapper = _wrappers[match.group(1)!];
      if (wrapper == null) continue;
      final call = _resolveCall(wrapper, match.group(2)!);
      if (call == null) continue;
      terms.add(_Term(raw: match.group(0)!, slot: call.slot, key: call.key));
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
        final decoded = _decodeSlot(term.slot, k, term.key);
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

      final call = _callRegex.matchAsPrefix(expression, i);
      if (call != null) {
        final resolved = _resolveCall(
          _wrappers[call.group(1)!]!,
          call.group(2)!,
        );
        if (resolved != null) {
          out.write(_decodeSlot(resolved.slot, rotation, resolved.key));
          i = call.end;
          continue;
        }
      }
      i++;
    }
    return out.toString();
  }

  static final RegExp _argRegex = RegExp(_string + r"""|[^,'\s][^,']*""");

  ({int slot, String? key})? _resolveCall(_Wrapper wrapper, String source) {
    final args = _argRegex.allMatches(source).map((m) => m.group(0)!).toList();
    if (wrapper.idxParam >= args.length) return null;
    final slot =
        _parseNum(args[wrapper.idxParam]).toInt() +
        wrapper.delta.toInt() -
        _base.toInt();
    String? key;
    if (_rc4 && wrapper.keyParam < args.length) {
      final raw = args[wrapper.keyParam].trim();
      if (raw.startsWith("'")) {
        key = _unescapeJs(raw.substring(1, raw.length - 1));
      }
    }
    return (slot: slot, key: key);
  }

  String _decodeSlot(int slot, int rotation, String? key) {
    final n = _array.items.length;
    final index = (((slot % n) + n) % n + rotation) % n;
    final item = _array.items[index];
    final text = _encoded ? _decodeString(item) : _unescapeJs(item);
    return key == null || key.isEmpty ? text : _rc4Decrypt(text, key);
  }

  static String _rc4Decrypt(String data, String key) {
    final s = List<int>.generate(256, (i) => i);
    var j = 0;
    for (var i = 0; i < 256; i++) {
      j = (j + s[i] + key.codeUnitAt(i % key.length)) % 256;
      final t = s[i];
      s[i] = s[j];
      s[j] = t;
    }
    final out = <int>[];
    var i = 0;
    j = 0;
    for (final c in data.codeUnits) {
      i = (i + 1) % 256;
      j = (j + s[i]) % 256;
      final t = s[i];
      s[i] = s[j];
      s[j] = t;
      out.add(c ^ s[(s[i] + s[j]) % 256]);
    }
    return String.fromCharCodes(out);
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
    final clean = expr.replaceAll(RegExp(r'\s+'), '').replaceAll('--', '+');
    if (!RegExp(r'^[0-9a-fA-Fx+\-*/()]+$').hasMatch(clean)) {
      throw FormatException('unsafe arithmetic: $expr');
    }
    return _Arith(clean).parse();
  }

  /// Undo JS string-literal escapes in a single pass.
  static String _unescapeJs(String value) => value.replaceAllMapped(
    RegExp(r'\\(?:x([0-9a-fA-F]{2})|u([0-9a-fA-F]{4})|([\s\S]))'),
    (m) {
      final hex = m.group(1) ?? m.group(2);
      if (hex != null) return String.fromCharCode(int.parse(hex, radix: 16));
      return switch (m.group(3)!) {
        'n' => '\n',
        'r' => '\r',
        't' => '\t',
        final c => c,
      };
    },
  );
}

class _StringArray {
  final String fnName;
  final List<String> items;

  const _StringArray({required this.fnName, required this.items});
}

class _Wrapper {
  final int idxParam;
  final double delta;
  final int keyParam;

  const _Wrapper({
    required this.idxParam,
    required this.delta,
    required this.keyParam,
  });
}

class _Term {
  final String raw;
  final int slot;
  final String? key;

  const _Term({required this.raw, required this.slot, this.key});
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
    while (pos < source.length && (source[pos] == '+' || source[pos] == '-')) {
      final op = source[pos++];
      final right = _term();
      value = op == '+' ? value + right : value - right;
    }
    return value;
  }

  double _term() {
    var value = _unary();
    while (pos < source.length && (source[pos] == '*' || source[pos] == '/')) {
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

  static bool _isDigit(String c) =>
      c.codeUnitAt(0) >= 0x30 && c.codeUnitAt(0) <= 0x39;

  static bool _isHex(String c) {
    final code = c.codeUnitAt(0);
    return (code >= 0x30 && code <= 0x39) ||
        (code >= 0x61 && code <= 0x66) ||
        (code >= 0x41 && code <= 0x46);
  }
}
