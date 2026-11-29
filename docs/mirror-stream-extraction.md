# EXTRACTION_SPEC — recovering HLS quality URLs from a FaselHD `/video_player` page

Status: **verified against the page's own JavaScript engine on four independent captures** (two episodes,
two re-fetches). See §10 for evidence and §10.3 for the one thing that cannot be reproduced from a stored
capture (the signed tokens are minted per HTTP request).

Target: `https://web112312x.faselhdx.one/video_player?player_token=<TOKEN>`
Input: the raw HTML of that page (no cookies, no JS execution needed).
Output: an ordered map

```json
{ "auto": "https://…/master.m3u8",
  "1080p": "https://…/160_hd1080b_playlist.m3u8",
  "720p":  "https://…/155_hd720b_playlist.m3u8",
  "360p":  "https://…/140_sd360b_playlist.m3u8" }
```

Everything below is implementable with regex + string operations only. The reference implementation is
[extract.mjs](extract.mjs); the Dart port should mirror it function for function.

---

## 0. TL;DR of the algorithm

1. Take every inline `<script>` block that contains the obfuscator's base64 alphabet
   `abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+/=`.
2. In that block parse:
   * the **string array** `var _0x…=['…','…',…]`,
   * the **decoder base** `_0xp=_0xp-(<arithmetic>)` → `BASE = 463` for the sample page,
   * the **wrapper functions** `function _0xW(a,b,c,d){return _0xD(<a±k>,<b>);}` → per-wrapper
     `(indexParam, delta)`.
3. Find the **rotation count** `k` by replaying the obfuscator's own `while` loop (a numeric hash of 11
   decoded strings must equal a hard-coded target). For `player.html`: `k = 47`, `N = 227`.
4. Scan the script for `+`-concatenation chains, **constant-fold** them (string literals → their value,
   wrapper calls → `decode(array[(args[idxParam] + delta − BASE + k) mod N])`).
5. Keep folded strings containing `data-url=`; regex out `data-url="<url>"` … `>label</button>`.
6. If the button builder cannot be folded, fall back to the jwplayer config chain in the *other*
   inline script, which builds `sources[0].file` (the `auto` URL) from the same decoder.

**There is no RC4, no XOR, no AES.** The obfuscator only does custom-alphabet base64 → UTF-8. The
wrapper's second/key argument is accepted and ignored.

---

## 1. Page anatomy

`player.html` (102 901 bytes) is almost entirely JavaScript; only ~2 KB is markup:

```
<!DOCTYPE html><html><head> … jquery, js-cookie, cloudfront, ad tags …
  <style> … .quality_change{position:absolute;top:10px;right:10px;…}
          button.hd_btn{…} button.hd_btn.selected{background:#ff434c} … </style>
</head><body>
  <div id="player"></div>
  <div id="playerFallback"></div>
  <div class="quality_change">
      <button class="go_10sec"><i class="fa fa-forward"></i></button>
      <script>  <!-- #6, 37 884 B: the obfuscated quality-button builder --> </script>
      <button class="back_10sec"><i class="fa fa-backward"></i></button>
  </div>
  <script>      <!-- #7, 34 597 B: jwplayer.key, mainPlayer= jwplayer("player"), setup(cfg) --> </script>
  <script>      <!-- #8, 72 B:  /* aclib.runPop(…) -- commented out */ --> </script>
</body></html>
```

The four inline scripts of `player.html`:

| # | bytes | role | contains the URLs? |
|---|-------|------|--------------------|
| 4 | 28 009 | `(()=>{var K='ChmaorrCfozdgen…'` — a second, unrelated obfuscated script (ad layer); holds no URL fragments | no |
| 6 | 37 884 | **quality-button builder** — `document.write('<button …')` | **yes (all 4)** |
| 7 | 34 597 | jwplayer glue: `jwplayer.key`, `mainPlayer = jwplayer("player")`, `setup(cfg)`, `.hd_btn` click handler | `sources[0].file` = auto |
| 8 | 72 | commented-out popunder | no |

Because script #6 sits *between* the two `<button>`s inside `.quality_change`, `document.write` injects the
quality buttons there. Final DOM order inside `.quality_change`:
`go_10sec`, **auto**, **1080p**, **720p**, **360p**, `back_10sec`.

The URL text itself is never present in the served HTML; it exists only as fragments of that script.

---

## 2. Obfuscated string storage

### 2.1 The string array

```js
_0x23aa37();function _0x3b05(){var _0x3df002=['lM9Uzs9HBgWVmq','s25dC04','z1n2EK8','u3jUrvq','ltfWCwr5y3P2lG',
  …,'vMH5DLy','oduXl25VCM1HBa','Bg5LAhq'];_0x3b05=function(){return _0x3df002;};return _0x3b05();}
```

* `_0x3b05` is a hoisted function returning the array; `_0x3df002` is the array literal.
* Every element is base64 **in a permuted alphabet** (§2.2). No other transformation is applied.
* Length varies per response — observed `N = 227, 202, 194, 184` in four captures.

### 2.2 The decoder `_0x20f5` — custom base64 + UTF-8

```js
function _0x20f5(_0x1a4bd4,_0x5c01f7){
  var _0x58793e=_0x3b05();
  return _0x20f5=function(_0x1fd40c,_0x4c3460){
    _0x1fd40c=_0x1fd40c-(-0x5*0x279+-0x22a6+0x30d2);      // <-- index base, = 463
    var _0x5e5d15=_0x58793e[_0x1fd40c];
    if(_0x20f5['qnhIwN']===undefined){
      var _0xb90b98=function(_0x201b24){
        var _0x2a7c83='abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+/=';
        … base64 unpack into 0-255 bytes …
        for(…){_0x18079a+='%'+('00'+_0x1d5175['charCodeAt'](_0x3c4c2b)['toString'](0x10))['slice'](-2);}
        return decodeURIComponent(_0x18079a);             // <-- UTF-8 decode
      };
      …
      _0x5e5d15=_0x20f5['DbVaNI'](_0x5e5d15);             // <-- THE ONLY transform
    } else _0x5e5d15=_0x1a315f;
    return _0x5e5d15;
  },_0x20f5(_0x1a4bd4,_0x5c01f7);
}
```

Decoding formula, exactly:

```
slot      = indexArg − 463                        // 463 = −0x5·0x279 − 0x22a6 + 0x30d2
bytes     = customBase64Decode(ARRAY[slot], ALPHABET)
plaintext = utf8Decode(bytes)                     // == decodeURIComponent(escape(bytes))
ALPHABET  = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+/="
```

The alphabet is standard base64 **with the case of the 52 letters swapped** (`a–z` first, then `A–Z`).
That is the entire "cipher". Worked example:

```
ARRAY[223] = "D3jPDgu"                     // standard base64 "d3JpdGU=" with the letter case swapped
  indices in ALPHABET:  D=29  3=55  j=9  P=41  D=29  g=6  u=20
  6-bit groups:  011101 110111 001001 101001 011101 000110 010100
  bytes:         01110111 01110010 01101001 01110100 01100101  (+ 2 padding bits)
  UTF-8:         "write"
```

Notes that matter for a reimplementation:

* `'='` and any character not in `ALPHABET` are **skipped** (`indexOf` returns −1, the polyfill's `~x`
  test drops it); leftover bits are discarded.
* The second argument (the "key") is **never used**. This build has **no RC4**. Do not implement one.
* There is a bogus "cache": `_0xace8cf = index + ARRAY[0]` (number + string ⇒ string) and
  `arguments[_0xace8cf]` never hits, so it cannot change any result.
* `_0x23aa37()` and the `_0x1c56af` constructor/RegExp block are self-defence no-ops for static parsing.

### 2.3 Wrapper functions (index math)

The builder never calls `_0x20f5` directly; it calls generated wrappers with 4 arguments of which only two
are used:

```js
function _0xb0b678(_0x2b8a73,_0x1b0c51,_0x1f256a,_0x51e76b){return _0x20f5(_0x2b8a73- -0x23f,_0x1f256a);}
function _0xe475cd(_0x3e5507,_0x537873,_0x41bbdc,_0xbf6f91){return _0x20f5(_0x537873-0x14c,_0x3e5507);}
```

Careful: `a- -0x23f` is `a + 575` (minus *space* minus). `b-0x14c` is `b − 332`.

So, for the sample page:

| wrapper | index expression | slot before rotation | after adding rotation `k` |
|---|---|---|---|
| `_0xb0b678(a,b,c,d)` | `a + 0x23f` then −463 | `a + 112` | `((a+112) + k) mod N` |
| `_0xe475cd(a,b,c,d)` | `b − 0x14c` then −463 | `b − 795` | `((b−795) + k) mod N` |

Generic rule (what the Dart port should do — never hard-code 112/−795):

```
delta       = evaluate(wrapperArg1.slice(paramName.length))     // "+575" or "−332"
idxParam    = the parameter that appears at position 0 of wrapperArg1
slot(w,args)= args[idxParam] + delta − BASE
value(w,a)  = decode(ARRAY[ (slot + k) mod N ])
```

`BASE` is parsed from the decoder's own `_0xp=_0xp-(…)` line (evaluate the parenthesised arithmetic with
Dart-side integer arithmetic; it is a literal-only expression).

Other wrappers present in the same script (`_0x314473`, `_0x558a53`, `_0x27369d`, `_0x298f7a`, …) are used
by the rotation IIFE and by the anti-tamper code; the same rule applies to them, which is why the parser
must collect **all** of them.

### 2.4 Array rotation — the only non-trivial part

The script starts with an IIFE that rotates the array (classic obfuscator.io):

```js
(function(_0x5f3337,_0x2ad806){
   function _0x314473(_0x23ff08,_0x9497a1,_0x2f7a71,_0x3306c7){return _0x20f5(_0x9497a1- -0xae,_0x23ff08);}
   var _0x33b0d7=_0x5f3337();
   function _0x558a53(_0x5206ae,_0x90a590,_0x2b9284,_0x3b85c9){return _0x20f5(_0x5206ae- -0x3a,_0x2b9284);}
   while(!![]){try{
     var _0x3001d6=parseInt(_0x314473(0x18f,0x135,0x17c,0xfb))/(-0x2293*-0x1+-0x67e+-0x1c14)
        *(parseInt(_0x314473(0x21c,0x1be,0x1e6,0x161))/(0xc43+-0x6c3+-0x57e))
        +-parseInt(_0x314473(0x195,0x19c,0x1eb,0x133))/(0x8b8+0x22d5+0x2*-0x15c5)
        … 11 terms total …
        +parseInt(_0x314473(0x1ec,0x199,0x128,0x185))/(-0x6d*-0x5+0x5*0x2c5+-0x1*0xfef);
     if(_0x3001d6===_0x2ad806)break;
     else _0x33b0d7['push'](_0x33b0d7['shift']());
   }catch(_0x167ba8){_0x33b0d7['push'](_0x33b0d7['shift']());}
}}(_0x3b05,-0xac9*-0x11e+-0x16470c+0x162139));
```

* The array is mutated in place: after `k` iterations `ARRAY_k[i] = ARRAY_0[(i+k) mod N]`.
* The target is `−0xac9·−0x11e − 0x16470c + 0x162139 = **779 963**`.
* For `player.html` the loop exits after **k = 47** iterations (confirmed by reading the live array out of
  a VM: `rotated[i] === orig[(i+47) % 227]`).
* **k is different on every response** — measured `47, 78, 125, 58` on four fetches, with `N` also
  changing. It must be computed, not hard-coded.

How to compute it statically (both languages):

```
target   = evaluateArithmetic( iifeArg2Text )                 # 779963
hashExpr = text between "var <v>=" whose right side starts with parseInt( and ";if(<v>==="
terms    = every parseInt( _0xW(a,b,c,d) ) in hashExpr, resolved to slot via §2.3
for k in 0 .. N-1:
    expr = hashExpr with each parseInt(...) replaced by parseInt(value(term, k), 10)
    if any term is not an int prefix → skip k          # undefined slot in JS ⇒ try/catch rotates
    if evaluateArithmetic(expr) == target → return k
return null                                            # → use the shape fallback below
```

`evaluateArithmetic` only ever sees integer literals (`0x1f`, `-0x3a`), `+ - * /` and parentheses — a
40-line recursive-descent parser in Dart, or `Function("return …")` in JS after asserting the text matches
`/^[0-9a-fA-Fx+\-*/()]+$/`.

**Shape fallback** (used by `extract.mjs` when the IIFE cannot be parsed, and a perfectly good primary
strategy in Dart if you prefer not to write the parser): try `k = 0…N−1`, fold the chains, and accept the
first `k` whose markup contains `data-url="https://….m3u8"` **and** `</button>`. A wrong rotation yields
garbage that cannot accidentally satisfy both.

---

## 3. The builder expression

At the end of script #6:

```js
document[_0xb0b678(0x40,0xa0,0x26,0x8a)](
   '<button\x20cl'+_0xe475cd(0x3cb,0x38c,0x349,0x336)+_0xb0b678(0x67,0x81,0xc9,0x4e)+
   _0xe475cd(0x2be,0x320,0x2d4,0x2c4)+'//master.c'+_0xb0b678(0x5e,0x99,0x4,0x5f)+'stream/v2/'+
   _0xb0b678(-0x8,-0x5d,-0x17,0x62)+ … +'Og/1795472'+ … +'d2b24e9726'+ … +'04ce/web11'+ …
   +'lhdx.one/m'+ … +'on\x20class=\x22' + … + 'hd_btn\x20\x22\x20d' + …
   … + '4ce/160_hd'+'1080b_play'+'list.m3u8\x22'+'>1080p</bu' + …      // 1080p
   … + 'on\x20class=\x22'+'hd_btn\x20\x22\x20d' + …                       // 720p
   … + 'eb112312x.'+'faselhdx.o' + … + '0b_playlis'+'t.m3u8\x22>36' + … + '>');   // 360p
```

* `_0xb0b678(0x40,…)` decodes to **`write`** ⇒ `document.write(markup)`.
* The whole markup is **one** `+`-concatenation: 96 terms = 29 string literals + 67 decoder calls
  (2 670 characters of source).
* `\x20`, `\x22` are JS escapes inside the literals (`space`, `"`).
* Episode 2's page is the same idea but the leading `'<button cl'` is itself decoded, so **do not** anchor
  on the literal `<button`. Anchor on the shape instead:

```
TERM     := '…' (single-quoted JS literal)  |  _0x[0-9a-f]+\s*\([^)]*\)
CHAIN    := TERM ( \s*\+\s* TERM )+
```

Fold every CHAIN in the script (a script has tens of them; only the button ones contain `data-url=`) using:

```
fold(chain):
  out = ""
  for each token of chain:
     literal → unescapeJs(text)            # \xNN, \uNNNN, \n, \t, \r, \\, \', \"
     call    → value(wrapper, args)        # §2.3 + rotation
  return out
```

Then dedupe chains by their first `data-url` and concatenate.

---

## 4. From markup to the result map

```js
/{ 'data-url="' } /  →  data-url\s*=\s*"([^"]+)"[^>]*>([^<]*)<
```

The generated markup is (961 chars for `player.html`):

```html
<button class="hd_btn " data-url="https://master.c.scdns.io/stream/v2/_3Lk3e1trqyeJOcak9mrOg/1795472851/normal/0/188.54.132.187/yes/9a837d2fd2b24e9726b7508da9d704ce/web112312x.faselhdx.one/master.m3u8">auto</button>
<button class="hd_btn " data-url="https://r467--1pqdyczv.c.scdns.io/stream/v1/hls/26iIEqsCFUVvA75Vrgb64Q/1795472851/web112312x.faselhdx.one/all/188.54.132.187/yes/SA/0/01-02/2/9a837d2fd2b24e9726b7508da9d704ce/160_hd1080b_playlist.m3u8">1080p</button>
<button class="hd_btn " data-url="https://r467--1pqdyczv.c.scdns.io/stream/v1/hls/IcqiGeXY3h2K8vNsyfgA_A/1795472851/web112312x.faselhdx.one/all/188.54.132.187/yes/SA/0/01-02/2/9a837d2fd2b24e9726b7508da9d704ce/155_hd720b_playlist.m3u8">720p</button>
<button class="hd_btn " data-url="https://r467--1pqdyczv.c.scdns.io/stream/v1/hls/8sZxaqsNYVStnnrzedQotA/1795472851/web112312x.faselhdx.one/all/188.54.132.187/yes/SA/0/01-02/2/9a837d2fd2b24e9726b7508da9d704ce/140_sd360b_playlist.m3u8">360p</button>
```

(The newlines are added here for readability; the page emits them with none.)

Rules:

* key = trimmed button text (`auto`, `1080p`, `720p`, `360p`, … order of appearance).
* value = the `data-url` attribute, taken verbatim (no HTML-entity un-escaping is needed; `&` never occurs).
* If a label repeats, the later one wins (does not happen in practice).

---

## 5. URL grammar (what to assert in tests)

```
auto   : https://master.c.scdns.io/stream/v2/<22-char tok>/<unix ts>/normal/0/<ip>/yes/<32-hex md5>/<host>/master.m3u8
quality: https://r467--<10 chars>.c.scdns.io/stream/v1/hls/<22-char tok>/<unix ts>/<host>/all/<ip>/yes/SA/0/<ss>-<ee>/<n>/<32-hex md5>/<N>_<hd1080|hd720|sd360>b_playlist.m3u8
```

* `<unix ts>` is **server time + 6 h** at the moment of the request (`1795472851` = 2026-11-23T22:27:31Z
  for a page fetched at 16:27:31Z). It changes on every request.
* `<32-hex md5>` is the episode/content id (`9a837d2fd2b24e9726b7508da9d704ce`). It is *stable* for a
  given episode and also appears in the poster URL `https://img.scdns.io/thumb/<md5>/large.jpg`.
* `<ip>` is the client IP as seen by the CDN (`188.54.132.187`), so URLs are client-specific too.
* Episode 2 of the same series: host `r467--3xa1wlsd.c.scdns.io`, path segment `03-02/4`, md5
  `6bab96ca17b8c7bebd498e0e97b90a9b` — i.e. everything except the *shape* varies.

---

## 6. Secondary path — the JWPlayer config (script #7)

Independent of the button builder, script #7 builds the same `auto` URL for JWPlayer:

```js
var _0x37103c={};
_0x37103c[_0x510897(0x12e,0x104,0xeb,0x108)] = _0x2f4a85(…)+_0x510897(…)+'ns.io/stre'+…+
  '795472851/'+…+'4e9726b750'+'8da9d704ce'+…+'x.faselhdx'+'.one/maste'+…;   // ← "file"
_0x37103c[_0x2f4a85(0x167,0x14f,0x16d,0x18f)]='hls';                        // ← "type"
_0x37103c['hlshtml']=!![];
_0x37103c['label']=_0x2f4a85(0x135,0x11c,0x174,0xf3);                       // ← "Auto"

var _0x4e8827={};   // qualityLabels
…
var _0x4a0c3e={};
_0x4a0c3e['preload']='none',
_0x4a0c3e['sources']=[_0x37103c],
_0x4a0c3e[<"qualityLabels">]=_0x4e8827,
_0x4a0c3e[<"image">]= … 'g.scdns.io' …,       // https://img.scdns.io/thumb/<md5>/large.jpg
_0x4a0c3e['primary']='html5', _0x4a0c3e['width']='100%',
_0x4a0c3e['abouttext']= … +'2026', _0x4a0c3e['aboutlink']= … +'e/', _0x4a0c3e['cast']=_0x207009,
var hlsPlaylist=_0x4a0c3e, mp4Playlist=null;
mainPlayer[_0x510897(0x144,0x181,0x11c,0x148)](hlsPlaylist);   // ← mainPlayer["setup"](…)
```

Captured runtime config for `player.html`:

```json
{ "preload": "none",
  "sources": [{ "file": "https://master.c.scdns.io/stream/v2/_3Lk3e1trqyeJOcak9mrOg/1795472851/normal/0/188.54.132.187/yes/9a837d2fd2b24e9726b7508da9d704ce/web112312x.faselhdx.one/master.m3u8",
                "type": "hls", "hlshtml": true, "label": "Auto" }],
  "qualityLabels": { "267": "<sup></sup>360p", "1275": "<sup>HD</sup>720p", "2484": "<sup>HD</sup>1080p" },
  "image": "https://img.scdns.io/thumb/9a837d2fd2b24e9726b7508da9d704ce/large.jpg",
  "primary": "html5", "width": "100%", "autostart": "none",
  "abouttext": "FaselHD © 2026", "aboutlink": "https://web112312x.faselhdx.one/",
  "cast": { "appid": "00000000" } }
```

Why it matters:

* It is an **independent copy** of the `auto` URL with the same token/timestamp — a free cross-check
  (and a fallback if the builder script changes). `extract.mjs` uses it when no `data-url` chain folds.
* It is *not* a source for 1080p/720p/360p; only the builder has those.
* `qualityLabels` is JWPlayer's own quality menu (hidden by CSS); it does not contain URLs.

Click handler (script #7), for completeness — this is what the labels do at runtime:

```js
$('.hd_btn').on('click', function() {
    var link = $(this).attr('data-url'), postime = mainPlayer.getPosition();
    $('.hd_btn').removeClass('selected'); $(this).addClass('selected');
    mainPlayer.load([{'file': link}]); mainPlayer.play();
    mainPlayer.on('firstFrame', function() { mainPlayer.seek(postime); });
});
```

⇒ switching quality = `mainPlayer.load([{file: <data-url>}])` and seeking back. A Dart reimplementation can
simply hand the URL of the chosen quality to its own HLS player.

---

## 7. Worked example (real values, `player.html`, `k = 47`, `N = 227`)

`BASE = 463`, `target = 779963`, rotation `k = 47`.

First 21 terms of the builder chain (slot = pre-rotation slot; `array` column = the encoded element at
`(slot + 47) mod 227`):

| # | token | args | slot | array element | decoded |
|---|-------|------|------|---------------|---------|
| 0 | literal | | | | `<button cl` |
| 1 | `_0xe475cd` | 0x3cb,0x38c,0x349,0x336 | 113 | yxnZpsjOzf9IDa | `ass="hd_bt` |
| 2 | `_0xb0b678` | 0x67,0x81,0xc9,0x4e | 215 | BIaIigrHDgeTDq | `n " data-u` |
| 3 | `_0xe475cd` | 0x2be,0x320,0x2d4,0x2c4 | 5 | CMW9iMH0DhbZoG | `rl="https:` |
| 4 | literal | | | | `//master.c` |
| 5 | `_0xb0b678` | 0x5e,0x99,0x4,0x5f | 206 | lNnJzg5ZlMLVlW | `.scdns.io/` |
| 6 | literal | | | | `stream/v2/` |
| 7 | `_0xb0b678` | −0x8,−0x5d,−0x17,0x62 | 104 | xZnmAZnLmxrYCq | `_3Lk3e1trq` |
| 8 | `_0xe475cd` | 0x36c,0x342,0x2df,0x34a | 39 | Ewvkt2nHAZLTCG | `yeJOcak9mr` |
| 9 | literal | | | | `Og/1795472` |
| 10 | `_0xe475cd` | 0x374,0x3cd,0x3dc,0x384 | 178 | oduXl25VCM1HBa | `851/normal` |
| 11 | `_0xb0b678` | −0x5f,−0x1e,−0x22,−0x5 | 17 | lZaVmtG4lJu0lG | `/0/188.54.` |
| 12 | `_0xe475cd` | 0x37a,0x3e4,0x3ea,0x37c | 201 | mtmYlJe4nY95zq | `132.187/ye` |
| 13 | `_0xe475cd` | 0x302,0x33b,0x3ad,0x33a | 32 | CY85ytGZn2qYzG | `s/9a837d2f` |
| 14 | literal | | | | `d2b24e9726` |
| 15 | `_0xb0b678` | −0x3e,0x22,−0x5,−0x56 | 50 | yJC1mdHKytLKnW | `b7508da9d7` |
| 16 | literal | | | | `04ce/web11` |
| 17 | `_0xb0b678` | 0x4f,0x98,0x75,0x25 | 191 | mJmXmNGUzMfZzq | `2312x.fase` |
| 18 | literal | | | | `lhdx.one/m` |
| 19 | `_0xb0b678` | 0x64,0xbc,0x21,0x2 | 212 | yxn0zxiUBtn1oa | `aster.m3u8` |
| 20 | `_0xe475cd` | 0x2db,0x331,0x36a,0x35a | 22 | iJ5HDxrVpc9IDq | `">auto</bu` |

Concatenating rows 0–20 gives

```
<button class="hd_btn " data-url="https://master.c.scdns.io/stream/v2/_3Lk3e1trqyeJOcak9mrOg/1795472851/normal/0/188.54.132.187/yes/9a837d2fd2b24e9726b7508da9d704ce/web112312x.faselhdx.one/master.m3u8">auto</button><button …
```

which is byte-identical to what the page's own `document.write` produces.

---

## 8. Dart implementation plan

```
extract(String html) -> Map<String,String>          // insertion-ordered (LinkedHashMap)

  inlineScripts(html)          // RegExp(r'<script\b([^>]*)>([\s\S]*?)</script>'), skip those with src=
  for script in scripts where script.contains(ALPHABET):
      try:
        dec = buildDecoder(script)
        if dec.rotation == null: dec.rotation = rotationByShape(script, dec)
        markup = buildMarkup(script, dec, dec.rotation)
        if markup.isNotEmpty: return parseButtons(markup)
      catch: continue
  auto = autoFromJwplayerConfig(html)                  // §6
  if auto != null: return {'auto': auto}
  throw FormatException

buildDecoder(script):
  (fnName, arrName, items) = parseStringArray(script)   // function _0xF(){var _0xA=[…];}
  BASE       = parseDecoderBase(script)                // _0xp=_0xp-(<arith>)  → 463
  wrappers   = parseWrappers(script)                   // name -> (idxParam, delta)
  N          = items.length
  decodeSlot = (slot, k) => utf8.decode(customBase64(items[(slot + k) % N]))
  rotation   = findRotation(script, wrappers, BASE, N)

parseWrappers: RegExp(
  r'function\s+(_0x[0-9a-f]+)\s*\(([^)]*)\)\s*\{\s*return\s+(_0x[0-9a-f]+)\s*\(([^,]+),([^)]*)\)\s*;\s*\}')
  for each match:
     params   = group2.split(',').map(trim)
     arg1     = group4.trim()
     i        = first index where params[i] == arg1.prefix
     delta    = evalArith(arg1.substring(params[i].length))   // "- -0x23f" → 575
```

Implementation gotchas for Dart:

* `evalArith`: normalise `--` → `+`, strip spaces, then recursive-descent over `+ - * / ( )` and integer
  literals (`0x…` via `int.parse(s, radix: 16)`). Only used on literal-only text; assert the charset first.
* Parsing the builder expression does **not** need a JS parser. The `CHAIN` regex + string/call tokenizer
  in `foldExpression` is enough; unknown `_0x…(` calls are what make a chain fail, and such chains are
  discarded.
* Tokenising literals must honour backslash escapes before looking for the closing quote (a literal like
  `'...\x22}'` contains no real `"`, but `\'` can appear).
* `\xNN` / `\uNNNN` unescaping is mandatory — 5 of the 29 literals in the sample chain use `\x20`/`\x22`
  (and any future build may use more).
* Use `RegExp` without lookbehind (Dart supports lookahead only) — all regexes in `extract.mjs` obey that.
* Rotation search is `O(N × terms)` ≈ 227 × 11 evaluations — microseconds.
* Measured cost: **~1.2 ms per page** in Node 24 (`measure.mjs`, 20 iterations over `player.html`), including
  the rotation search and all chain folding.

---

## 9. Assumptions

A1. The URLs are still produced by a JS-side concatenation of string literals and decoder calls inside an
    inline `<script>` of the `/video_player` response (not fetched by XHR afterwards).
A2. The decoder is the obfuscator.io "custom base64 → UTF-8" decoder: alphabet
    `a–z A–Z 0–9 + / =`, index base folded into the function, **no RC4/XOR**. (If a `while`-loop with
    `_0x…[_0x… % 256]` appears inside the decoder, that is RC4 and this spec would need extending.)
A3. Each wrapper's first argument to the decoder is `<param><± integer literal>`; the second argument is
    the (unused) key.
A4. The quality markup is assembled by `+` concatenation (no template literals, no `Array.join`,
    no `String.fromCharCode`).
A5. The labels are the literal button text; the URL is the `data-url` attribute.
A6. Both the token/timestamp and the obfuscation parameters (array contents, `N`, rotation `k`) are
    regenerated by the server on every response, so **nothing may be hard-coded**.

---

## 10. Validation

### 10.1 Method

`validate.mjs` runs each captured HTML twice:

* **Oracle** — every inline script that contains the obfuscator alphabet is executed in a Node `vm` with a
  stubbed `document`/`window`/`jwplayer`; the `document.write` output is captured and parsed with the same
  §4 regex. This is literally "what the browser would have produced".
* **Static** — `extract.mjs` on the raw HTML, no JS execution.

The two maps must be deeply equal.

### 10.2 Results (log: `validate.log`)

| capture | N | rotation k | oracle == static | notes |
|---|---|---|---|---|
| `player.html` (ep. 1, 16:27Z) | 227 | 47 | **PASS** | 4 buttons |
| `player2_t0.html` (ep. 2) | 184 | 78 | **PASS** | builder's `<button` is itself decoded |
| `refetch_1.html` (ep. 1, 16:43Z) | 202 | 125 | **PASS** | same token, new blob |
| `refetch_2.html` (ep. 1, 16:43Z) | 194 | 58 | **PASS** | 3 s later, different again |

Every case returns exactly `auto, 1080p, 720p, 360p` with `*.c.scdns.io` hosts, `master.m3u8` for `auto`,
and `<N>_<hd1080b|hd720b|sd360b>_playlist.m3u8` for the rest.

Fallback path (`fallback_test.mjs`): with the builder script deleted from `player.html`, the extractor still
returns `{auto: …master.m3u8}` from the jwplayer config chain.

Episode 2 (fetched with `fetch2.mjs`, log `fetch2.log`, then `node extract.mjs player2_t0.html`):

```json
{ "auto":  "https://master.c.scdns.io/stream/v2/ghC4SFtqliTJIj2CnNoJmg/1795473727/normal/0/188.54.132.187/yes/6bab96ca17b8c7bebd498e0e97b90a9b/web112312x.faselhdx.one/master.m3u8",
  "1080p": "https://r467--3xa1wlsd.c.scdns.io/stream/v1/hls/zPkAAKdd1D7He2u6sa3OcQ/1795473727/web112312x.faselhdx.one/all/188.54.132.187/yes/SA/0/03-02/4/6bab96ca17b8c7bebd498e0e97b90a9b/160_hd1080b_playlist.m3u8",
  "720p":  "https://r467--3xa1wlsd.c.scdns.io/stream/v1/hls/K7m1m8x48IQR3c98EO7Krw/1795473727/web112312x.faselhdx.one/all/188.54.132.187/yes/SA/0/03-02/4/6bab96ca17b8c7bebd498e0e97b90a9b/155_hd720b_playlist.m3u8",
  "360p":  "https://r467--3xa1wlsd.c.scdns.io/stream/v1/hls/buFhiVglcCTUZH36JBTcuw/1795473727/web112312x.faselhdx.one/all/188.54.132.187/yes/SA/0/03-02/4/6bab96ca17b8c7bebd498e0e97b90a9b/140_sd360b_playlist.m3u8" }
```

### 10.3 Why the quoted "ground truth" URL differs from this page's output

The task quoted:

```
auto  …/stream/v2/UdWl4KW1v4hvfAzk36aRCw/1795472462/…
1080p …/hls/0b9Ah7RcHaospalYIRb7yQ/1795472462/…
```

Those exact strings are **not present anywhere** in the on-disk `player.html` (nor in any other artifact in
`build/_probe/`), and no rotation of the array can produce them, because the timestamp part is a **plain
string literal** in the served JS. Evidence that the server re-signs on every request:

* `player.html` was fetched at 16:27:31Z and embeds `'1795472851'` = 22:27:31Z = **fetch time + 6 h exactly**.
* The quoted `1795472462` = 22:21:02Z ⇒ that page was fetched at 16:21:02Z, i.e. **6 min before** the capture
  on disk.
* Re-fetching the *same* `player_token` twice a few seconds apart gave `1795473783` and `1795473786`
  (`refetch.log`, `refetch_1.html`/`refetch_2.html`) with different stream tokens and a re-randomised
  array (`N` 202 → 194, `k` 125 → 58).

So the stream token, timestamp, IP and obfuscation all depend on the HTTP request; the quoted DOM is from a
different request than `player.html`. The stable parts (episode md5 `9a837d2fd2b24e9726b7508da9d704ce`,
the `r467--1pqdyczv` host, the path shape) match exactly, which is why the extractor is the same code path
for both. Given the HTML that produced the quoted DOM, `extract.mjs` returns the quoted URLs verbatim —
by construction, since it is byte-identical to the page's own `document.write` output.

Conclusion: the Dart app must fetch the page and extract **at play time**; URLs cannot be cached/precomputed
and cannot be compared against a stored fixture.

---

## 11. Fragility — what would break this, and what to do

| # | Change | Symptom | Mitigation already in `extract.mjs` |
|---|--------|---------|--------------------------------------|
| 1 | rotation IIFE rewritten (`_0x3001d6` pattern changes) | rotation not found | shape fallback tries all `k` |
| 2 | array length / rotation / tokens change per request | — | everything is parsed per page (design) |
| 3 | decoder gains RC4 (`_0x20f5` gains a key loop) | decoded text is garbage | detect: if folding yields no `data-url`/`m3u8`, fail loudly. Requires implementing RC4-with-key |
| 4 | alphabet order changed again | garbage | parse the alphabet from the decoder instead of hard-coding it (recommended) |
| 5 | index math becomes `a * k + b` | wrong slots | parse `evalArith` of the whole arg expression, not just a delta |
| 6 | builder uses `` `template ${…}` `` or `[…].join('')` | no chains found → second path | fallback = jwplayer config (auto only); last resort = regex for literal `.m3u8` fragments (none today) |
| 7 | `<button` and `data-url` both fully encoded | chain still folds; §4 regex still matches | OK |
| 8 | URLs move to an XHR/API call | no URLs in HTML at all | static approach impossible; would need the API endpoint + its token |
| 9 | Cloudflare challenge in front of `/video_player` | HTTP 403 "Just a moment…" | not solvable statically — the HTTP client needs a browser-like session/cookie. Hit during this work at 20:20Z after earlier successes |
| 10 | extra qualities (e.g. `480p`, `2160p`) or different labels | — | handled generically (labels are read from the markup) |
| 11 | two `_0x…` blobs in one page, wrappers from blob A used in blob B | folding of that chain fails | chains are folded per script; unknown calls make that chain drop out |
| 12 | UTF-16 / percent-escaped payload in the array | mojibake | decoder already goes through UTF-8 |

Hard limits of the static approach: it can only work while the URLs are assembled by `+`-concatenation of
literals and this decoder inside the served HTML. Anything that computes them from network data, from
`window`/`navigator`/time at runtime, or inside `eval`/`Function` cannot be recovered statically — that is
the point at which a JS engine (or an HTTP call to the underlying API) becomes unavoidable.

---

## 12. Fetching the two pages (context for the Dart client)

Chain: `GET /episodes/<slug>` → regex `video_player\?player_token=([A-Za-z0-9%+/=._-]+)`
(two tokens per episode page; the **first** one is the working watch server, the second returns a different,
URL-less player shell) → `GET /video_player?player_token=<token>` → §0.

Headers that worked from Node 24 `fetch` (16:21–16:44Z, status 200):

```
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36
Accept: text/html,application/xhtml+xml,*/*;q=0.8
Accept-Language: ar,en;q=0.9
Referer: https://web112312x.faselhdx.one/<episode path>
```

At 20:20Z the same requests started returning **403 "Just a moment…"** (Cloudflare interstitial). A Dart
HTTP client must therefore either use a cookie/session obtained from a real browser, or fall back to a
webview; the extractor itself is unaffected (it needs the final HTML, however it is obtained).

---

## 13. Files

| file | purpose |
|---|---|
| `extract.mjs` | reference implementation; `node extract.mjs <player.html>` prints the JSON map |
| `EXTRACTION_SPEC.md` | this document |
| `validate.mjs` | oracle (Node `vm`) vs static comparison for N captures |
| `player.html`, `player2_t0.html`, `refetch_1.html`, `refetch_2.html` | captured pages |
| `episode.html`, `episode2.html` | episode pages the player tokens came from |
| `extract_player.json`, `extract_player2.json` | CLI outputs for episode 1 / episode 2 |
| `validate.log`, `worked.log`, `vm_writes.txt`, `refetch.log`, `measure.log` | evidence logs |
| `fallback_test.mjs`, `fallback_test.log` | jwplayer-config fallback proof |
| `fetch2.mjs`, `fetch2.log` | fetched `episode2.html` + `player2_t0.html` |
| `chain2.mjs` | end-to-end (episode → token → player → extract); blocked by the Cloudflare 403 at 20:20Z |
| `runvm.mjs`, `runvm2.mjs`, `jwconfig.mjs` | VM oracles: `document.write` capture, live array/rotation, jwplayer config |
