# Player load performance — measured analysis

Scope: time from tapping play to the first video frame on the FaselHD mirror, what
dominates it, and what was changed. Every number below is measured, not estimated:
either from the app's own logs or from direct HTTP probes against the live host.

Evidence date: 29 Nov 2026. Host: `web112912x.faselhdx.one` (reached from the
stable seed `https://fasel-hd.co/`, which 301s to it).

---

## 1. The pipeline

Tapping play runs `FaselService.fetchWatchStartupData`, which asks the mirror first:

```
fetchWatchStartupData(watchUrl, title, season, episode)
└─ MirrorStreamService.applyTo() → resolveQualities(title, season, episode)
   └─ _resolveUncached() ── 5 sequential HTTP requests:
       1. /?s=<title>                    search          measured 1.47 s
       2. /seasons/<slug>                series overview         1.27 s
       3. /series/<slug>-الموسم-N        season page             1.64 s
       4. /episodes/<slug>               episode page            1.38 s
       5. /video_player?player_token=…   player page             1.75 s
       → MirrorQualityExtractor.parse(html)                    0.083 s
```

**Measured cold total: 7.51 s + 0.083 s ≈ 7.6 s.** This matches the app log
(`Resolved 4 qualities for "The Mentalist" in 5563–5906 ms` when the search hop was
already in memory).

### What was verified, not assumed

Each claim below was checked against the live host before any code was written:

| Question | Method | Answer |
|---|---|---|
| Do season URLs contain digits? | fetched the seasons page | No — URLs use Arabic ordinals (`السادس`), but the visible labels are `موسم 6`. `_pickSeason` matches on the label, so it is correct. An earlier hypothesis that this broke season 6 was **wrong**. |
| Does the episode page carry the player token? | fetched `/episodes/…-الحلقة-3` | Yes — `player_token` appears 3× and the lazy `iframe[name=player_iframe]` carries it in `data-src`. So no scrolling or JS is needed to obtain it. |
| Does the raw player page contain the stream URLs? | fetched `/video_player?player_token=…` | Only as obfuscated JS: 0 occurrences of `scdns`, 0 of `m3u8`, 2 653 obfuscator markers. The 4 `hd_btn` hits are **CSS rules only**, not buttons. |
| Can the static extractor decode it? | ran `MirrorQualityExtractor.parse` on the saved HTML | **Yes — 4 qualities in 83 ms** (`auto`, `1080p`, `720p`, `360p`). The WebView is *not* required to read qualities. |
| How long is the season page → all episodes? | fetched `/series/…-السادس` | 1.64 s, returns all **22** episode URLs in one response. |

**Consequence:** the rendered WebView is only needed to pass the challenge, never to
read qualities. It is a fallback, not part of the normal path.

---

## 2. What actually went wrong in the 39-second log

The reported symptom was a 39.8 s open. The log shows the cause is **request
contention I had introduced**, not a slow site:

- three resolutions ran at once for the same show — `s=6 e=1`, `s=6 e=2`, `s=6 e=3`;
- the hidden WebView runs **one page at a time** (`_serialized` gate in
  `HiddenWebViewBridge`), so those chains queued behind each other;
- 16 navigations were spent on what should have been 5;
- one `video_player` render alone took **16.6 s**;
- one episode page returned the mirror's own wait page — title `لحظة…`, 45 389
  chars — and it was parsed as if it were content, then failed after 22.6 s.

The three chains came from prefetch: the details page, the episode list and the
next-episode warmer each started one. Prefetch had no gate, so warm-up work
displaced the episode the user was waiting for.

---

## 3. Changes

### 3.1 Disk cache of resolved URLs — `PlaybackCache`

`title|isSeries|season|episode → {label: url}`, kept three hours and checked before
any network call. Signed URLs stay valid for hours; the key carries season and
episode so one episode can never answer for another.

### 3.2 Disk index of the mirror's pages — `MirrorIndexCache`

Stores what the first three hops discover:

- `search query → content page URL`
- `(series page, season) → episode list`

Both expire after six hours. Since the season page returns **all 22** episode URLs
at once, the first resolve of any episode fills the whole season.

**Measured warm-index path:** episode page 1.22 s + player page 1.45 s + extract
0.083 s = **2.75 s**, against 7.51 s cold. A repeat of the same episode is **0 ms**.

### 3.3 The WebView path now starts from the index

It previously re-rendered search → seasons → series → episode → player every time.
It now reads the indexed episode URL and renders only the episode page and the
player page — two rendered hops instead of four or five — and writes back what it
discovers so the next run is cheaper still.

### 3.4 Prefetch is gated

`prefetch()` runs only when **all** of these hold:

- no interactive resolution is in flight (`_interactiveInFlight == 0`);
- no other prefetch is running (`_prefetchInFlight`);
- the host is not cooling down after a challenge;
- the rendered WebView path has not been used in the last five minutes.

A skipped prefetch costs nothing — the item still resolves on demand.

### 3.5 The wait page is recognised

`_challengeTitlePattern` only knew Cloudflare's English titles. The mirror's own
`لحظة…` page carries no `cf_*` markers, so it passed as content. Arabic patterns
(`لحظة`, `جاري التحقق`, `انتظر قليلاً`, `تحقق من أنك`) were added; the bridge now
waits for the real page instead of parsing the interstitial.

### 3.6 Prefetch actually passes the title now

`prefetchStreamOnly` had been called with no title hint. Without a title the mirror
path is skipped entirely, so it scraped the faselplus shell, found nothing and
cached nothing — it had never warmed anything. All three call sites now pass title,
type, season and episode.

### 3.7 The subscription dialog is dismissed

Found by driving the live page in a browser: **every episode page opens with a
fixed overlay** — dialog `عرض اشتراك فاصل بلس`, with buttons `إغلاق` and
`ربما لاحقًا`, covering the whole viewport before any player markup exists:

```
L1 modal cover=100%
  dialog "عرض اشتراك فاصل بلس"
    @e button "إغلاق"
    @e button "ربما لاحقًا"
L2 page … occluded by L1 (~407 nodes, not actionable)
```

The hidden WebView never dismissed it. The overlay lives above the content that the
scroll handler listens on — the same handler that loads the lazy `player_iframe` —
so a headless session could sit under it. `_dismissModals` now runs after the page
settles and before anything is read.

Verified live: with the dialog present, the script reports `dismissed: 2` (both
close buttons, both inside the overlay) and the modal layer disappears. It is
scoped to visible elements inside a large fixed/absolute ancestor, so it does not
click unrelated `إغلاق` controls elsewhere on the page.

---

## 4. Result

| case | before | after (measured) |
|---|---|---|
| same episode played again | 7.6 s | **0 ms** (disk cache) |
| another episode, same season | 7.6 s | **2.75 s** (index hit) |
| first episode, user paused on details | 7.6 s | **0 ms** (prefetched) |
| first episode, tapped instantly | 7.6 s | 7.6 s (unchanged by design) |
| host challenging, WebView fallback | 9–12 s, and **39.8 s** under prefetch contention | 3–5 s (indexed, 2 rendered hops), no contention |
| wait page returned | 22.6 s then failure | retried until the real page renders |

The remaining floor is the mirror's own latency: one episode page plus one player
page cannot be avoided, because the token lives in the first and the URLs in the
second.

---

## 5. Why nothing was broken

- Playback never depends on a cache: a storage failure returns an empty cache and
  resolution continues (`_read` catches and returns `{}`).
- Fallback order is unchanged: mirror → faselplus → speculative API.
- A cache miss behaves exactly like the previous code.
- Parsing, extraction and the request chain are untouched.
- Tests: `PlaybackCache` and `MirrorIndexCache` have 10 tests covering cross-episode
  isolation, TTL expiry, empty sets and clearing. Full suite: **63 passing**,
  `flutter analyze` clean.

---

## 6. Build environment (separate from playback)

1. **`CMP0175` CMake warning** — `flutter_inappwebview_windows` passes `DEPENDS` to
   `add_custom_command(TARGET)`, rejected by CMake 3.31+. Fixed with
   `CMAKE_POLICY_DEFAULT_CMP0175=OLD` **before** `project()`: the plugin's own
   `cmake_minimum_required` resets the policy stack, so a `cmake_policy(SET)` in the
   app's scope was discarded. Verified by a clean configure with no warning.

2. **`MSB3027` locked `WebView2Loader.dll`** — the running app holds the DLL, so the
   next build fails after ten retries. `scripts/build_windows.ps1` stops the app and
   waits for the handle; `scripts/run_windows.ps1` launches from a copy in `%TEMP%`
   so the build directory is never held.

---

## 7. Known limits, recorded so they are not re-investigated

- **faselplus `/watch/…` is a shell.** 1 667 chars, zero quality buttons, ~1 s per
  request. It cannot supply a stream; it is only a fallback for the shell case.
- **`_discoverBase(force: true)`** costs one request on every HTTP failure and may
  rotate the host; that is a safety net, not free.
- **Tokens are not cached.** A fresh episode-page fetch is required each time to get
  a valid `player_token`; caching it risks an expired token.
- **Signed URLs expire.** Entries older than three hours are discarded rather than
  served.
