# Engineering knowledge — fasel_plus

Verified facts only. Each entry records how it was confirmed.

---

## FaselHD mirror: how the m3u8 URLs are built

**Date:** 2026-11-29
**Environment:** Flutter 3.50 / Dart 3.14, mirror host `web112912x.faselhdx.one`, player page `/video_player?player_token=…`

**Problem:** the player needs the stream URL, but the page contains none in plain form.
Wanted: understand the construction so the URL can be obtained as cheaply as possible.

**Findings (verified):**

1. **There is no API endpoint for the sources.** Network capture of a full player
   page load recorded 18 requests — scripts (jwplayer, jquery, js-cookie), fonts,
   the thumbnail `img.scdns.io/thumb/<playback_id>/large.jpg`, cast SDKs — and
   **zero** requests returning a playlist or sources. Nothing like `/api/`,
   `getSources`, `sources:` or `.php` exists in the page.

2. **The episode page does not carry the URLs.** Measured on
   `/episodes/…-الحلقة-3`: `scdns=0`, `m3u8=0`, `hd_btn=0`, `player_token=3`.
   It only holds the token in the lazy iframe's `data-src`. So the player page is
   mandatory — one extra request cannot be avoided.

3. **The player page carries them only as obfuscated JS.** Same page:
   `scdns=0`, `m3u8=0`, `hd_btn=4` — and all four `hd_btn` hits are **CSS rules**
   (`button.hd_btn{…}`), not markup. There are 2 653 `atob|eval(|_0x` markers, so
   the URLs are produced by `javascript-obfuscator` (string table + base64 + RC4
   variant) and written into the DOM at runtime.

4. **The URLs cannot be constructed client-side.** Shape (from the rendered DOM):

   ```
   auto  https://master.c.scdns.io/stream/v2/<tok>/<unix_ts>/normal/0/<ip>/yes/<playback_id>/<mirror_host>/master.m3u8
   1080p https://r467--<x>.c.scdns.io/stream/v1/hls/<tok>/<unix_ts>/<mirror_host>/all/<ip>/yes/SA/0/02-02/1/<playback_id>/…
   ```

   `<tok>` is a server-minted, per-request signed segment and `<unix_ts>` is its
   expiry. The playback id (`4fd474dc41ae9845b0d6070c846a289b`) *is* known — it is
   the `playback` query value of the faselplus watch URL without dashes, and it
   also appears in the thumbnail URL — but without `<tok>` the URL is unusable.

5. **The decoder is not globally reachable.** `_0x3ca5` and `_0x568d` are
   `undefined` on `window` (they live inside an IIFE), so the page cannot be asked
   to decode for us without running its scripts — i.e. a browser or WebView.

**Conclusion / solution:** the cheapest reliable path is exactly two HTTP requests
plus a static deobfuscation:

| step | cost | why unavoidable |
|---|---|---|
| `/episodes/<slug>` → `player_token` | ~1.2–1.4 s | only place the token exists |
| `/video_player?player_token=…` | ~1.5 s | only place the URLs exist |
| `MirrorQualityExtractor.parse` | ~83 ms | constant-folds the obfuscator |

A rendered WebView is **not** needed: the static extractor produced the same four
qualities (`auto`, `1080p`, `720p`, `360p`) as the live rendered page, in 83 ms
versus 4–12 s of page rendering. Verified by comparing
`MirrorQualityExtractor.parse` output against `button.hd_btn[data-url]` read from
the live DOM in Chrome: identical labels and identical URL shapes.

### Second round: every lighter path was tested and none exists

| lever | test | result |
|---|---|---|
| API endpoint for sources | 18-request network capture + full HTML URL scan | **none**: 0 `admin-ajax`, 0 `/api/`, 0 external endpoint |
| leaner response variant | `X-Requested-With`, `Accept: json`, mobile UA | no change (mobile UA → `302`) |
| gzip | 4 alternating runs per variant | **already automatic** in `dart:io`; 65 456 B vs 155 KB, and faster (0.63 s vs 0.76 s), so the earlier 1.6 s reading was an outlier |
| skip the episode page | measured token offset | token sits at **69.7 %** of a 108 802-char page and the page carries 0 URLs, so no Range fetch helps |
| pre-filter scripts by marker | per-script fold timing | **hypothesis disproved**: the script that yields the URLs (`30 525 B`) contains no `hd_btn`/`data-url` literal; the one that does (`36 509 B`) yields nothing. A marker filter would have broken extraction. |
| scan scripts instead of whole page | full vs scripts-only | 7.78 ms vs 6.82 ms — **~1 ms**, and it would break server-rendered buttons |
| isolate overhead | `Isolate.run` vs inline, 5 runs each | 8.41 ms vs 9.61 ms — no measurable cost |
| connection reuse | code inspection | `NetworkClient` is a singleton with keep-alive, `maxConnectionsPerHost = 30` |
| wall-clock floor | episode + player, gzip | **2.69 s / 65 456 B** |
| parse | warm, 5-run average | **~8–13 ms** |

**Measured floor: 2.69 s and 65 KB per cold episode, 0 requests on replay
(disk cache), 2 requests for a sibling episode (index).** There is no lighter
reliable path; the remaining time is the site's own latency.

**Verification:** direct HTTP probes of both pages; extractor run on the saved
HTML; live DOM read of the same page; network capture with 18 recorded requests.

**Sources:** the site itself (measured), no third-party documentation applies.

**Notes:** the host family rotates (`webNNNNNx.faselhdx.one`), reached from
`https://fasel-hd.co/`. A rotated host or an expired `<unix_ts>` invalidates cached
URLs, which is why cached URLs are dropped after three hours.

---

## CDN hosts: `master-premium` works, segment host has no premium edge

**Date:** 2026-11-29
**Environment:** `*.c.scdns.io` (Cloudflare-fronted), live signed URLs

**Problem:** is `master.c.scdns.io` replaceable by `master-premium.c.scdns.io` for a
faster paid edge?

**Measured (same signed URL, host swapped):**

| host | result |
|---|---|
| `master.c.scdns.io` | `200`, 962 B, ~0.65–1.56 s |
| `master-premium.c.scdns.io` | `200`, 962 B, ~0.61–0.92 s |
| `r467--<id>-premium.c.scdns.io` | **`000`** — does not resolve |

Both hosts returned the same three variants (2 672 748 / 1 341 596 / 287 375 bps),
so the signature does **not** cover the host and the swap is safe.

**Scope, important:** only the **master playlist (~1 KB)** moves. The video
segments are relative names (`160_hd1080b_segment_1.ts`) resolved against the
variant playlist, which lives on a separate `r467--<id>.c.scdns.io` host — and that
host has **no** premium variant. Segments measured at ~250–343 KB/s from `r467`.
So this does not make the media itself download faster.

**Solution:** `MirrorStreamService.withPremiumHost()` rewrites `//master.c.scdns.io`
→ `//master-premium.c.scdns.io`, leaving every other host untouched and the rest of
the signed path intact. Applied to the quality map in `applyTo` and to
`resolveStreamUrl`. Covered by 4 tests (idempotence, other hosts untouched, empty).

**Verification:** direct HTTP on a freshly deobfuscated signed URL; DNS resolves both
hosts to the same Cloudflare IPs; variant playlist contents compared bitrate by
bitrate.

---

## Faselplus avatar set: only 10–19 still exist

**Date:** 2026-11-29
**Environment:** `https://www.faselplus.ac`, Chrome 131 UA

**Problem:** the avatar grid showed broken images.

**Cause:** `kAvatarCount = 19` assumed `1.png` … `19.png` all exist. An audit of
every URL found:

| numbers | response |
|---|---|
| `10`–`19` | `200 image/png` (58–162 KB) |
| `1`–`9` | `302` → `/onboarding`, i.e. an HTML page, not an image |

**Solution:** the avatar range now starts at `kAvatarFirstIndex = 10` with
`kAvatarCount = 10`. Accounts created earlier may still hold a URL from the dead
range; `AppCachedImage` renders its error widget for those instead of crashing.

**Verification:** one request per number, checking status **and** `Content-Type`
(a `302` that ends on HTML is not an image even when curl reports 200).

---

## Subscription modal covers every episode page

**Date:** 2026-11-29
**Environment:** mirror `web112912x`, Chrome 158

**Problem:** a headless WebView session could sit under a dialog and never see the
player markup.

**Cause:** every episode page opens with a fixed overlay
(`dialog "عرض اشتراك فاصل بلس"`, buttons `إغلاق` and `ربما لاحقًا`) covering 100 %
of the viewport, present before any player markup exists. Verified by reading the
accessibility tree on a fresh load: `L1 modal cover=100%`, page `occluded by L1`.

**Solution:** `hiddenWebViewDismissModalsJs` runs after the page settles and before
anything is read. It only clicks visible buttons whose exact text matches a known
dismiss label, inside an ancestor that is `fixed`/`absolute` and covers more than
25 % of the viewport.

**Verification:** with the dialog present the script reported `dismissed: 2` (both
close buttons) and the modal layer disappeared from the accessibility tree.

**Notes:** the dialog returns on every navigation, so dismissal must run per load,
not once per session.
