# Mirror gateway, search and playback investigation

## Evidence boundary

BrowserSkill captures were made on 2 December 2026 in Chrome 158. Playback was measured with the site's own HLS files through native Dart HTTP (master, variant and segment status). No iOS device is connected to this Windows machine, so AVPlayer itself (`CoreMediaErrorDomain -12660`) is still not reproduced here.

## Gateway → final host

Measured chain (`fasel-hd.co`):

```
https://fasel-hd.co/            301
https://www.faselhd.cc/         302
https://web12218x.faselhdx.one/ 200   ← final content host
```

The earlier `web1220x` host redirected to `www.faselhd.cc`, which answered a bot-wait document (`لحظة…` / "إجراء التحقق من الأمان"); that document is not the library and must never be parsed as search results. The final host serves the WordPress landing page, search cards, season/episode pages and the player; `faselhd.cc` / `fasel-hd.co` are gateways only.

Practical consequences implemented:

- Discovery follows redirects to a non-gateway host; gateway URLs are not accepted as a content base.
- Any `200` document that matches the wait/challenge markers is treated as blocked, not as "no results".
- The rendered WebView path adopts the host the browser actually landed on before parsing relative card URLs, so a gateway seed cannot poison every later hop.
- Recovery captures the final URL, rendered HTML, effective User-Agent and cookies in **one** navigation, and refuses to accept a gateway/wait document.

## Header evidence

Final-host document request (captured):

| Header | Value |
|---|---|
| User-Agent | real Chrome 158 on Windows |
| sec-ch-ua | `Chromium 158, Not.A/Brand 24, Google Chrome 158` |
| sec-ch-ua-platform / mobile | `Windows` / `?0` |
| sec-fetch-* | `document` / `navigate` / `cross-site` |

There is no Brave identity, no `sec-ch-ua-arch/full-version/sec-gpc`. The code previously sent a Brave/Windows high-entropy hint set even when the effective User-Agent was Safari on iOS — a half-identity Cloudflare can refuse.

HLS request evidence (episode segment, capture `d811af456a39b`):

- `Origin: https://web12218x.faselhdx.one`
- `Referer: https://web12218x.faselhdx.one/`
- browser User-Agent, **no content-site Cookie header**
- `200` `video/mp2t`

Application headers now match that shape: honest effective User-Agent, no invented client hints, source origin with root Referer, `sec-fetch-dest/mode/site` (`empty`/`cors`/`cross-site`) as the browser sends for each playlist/segment, and content cookies are no longer copied onto every CDN playlist/segment request.

## Live end-to-end verification (this machine)

`tool/live_media_probe_test.dart` (disposable, not shipped) resolved a series episode through the app's own resolver and fetched the supplied URLs with `faselMediaHeaders`:

```
LIVE master=200/application/vnd.apple.mpegurl
     variant=200/application/vnd.apple.mpegurl
     segment=200/video/mp2t (~60 KB)
```

A movie resolution from the existing live test also returned `auto/1080p/720p/360p` on the final host, and the URLs are used exactly as supplied (no automatic `master-premium` host substitution).

## Player recovery fixes

- A refused link may renew **once** per load; a failed renewal no longer returns a cached URL that already failed.
- Fallback now walks unique URLs actually not attempted yet, instead of cycling quality labels that alias the same URL.
- `initialize()` and renewal are bounded by timeouts, and stale completions are disposed/ignored by load+init+generation checks.
- A zero-position buffering stall gets at most one grace window, so the loading overlay cannot spin forever.
- User-visible failure is terminal after the bounded chain instead of an endless retry loop.
- Logs for startup/fallback no longer print full signed URLs.

## Weekly/latest episodes → player

Latest-episode cards carry the season/episode labels in their title or `data-episode`/`data-type`, not always in a remove button. The parser now keeps that metadata and no longer labels every `/watch/` URL as an episode (a movie watch URL stays a movie). The card opens the player with the **raw** title and explicit `season`/`episode`, so the mirror receives the exact episode instead of a cleaned show name. `/title/?episode_id=…` redirects match provider IDs exactly, honour an explicit `season_id`/season ordinal, and fail closed instead of playing the first episode.

## Subscription gate

- No 15-second heartbeat. Checks run on cold open and on resume after a real background transition, coalesced so duplicate lifecycle callbacks do not stack requests.
- A denial no longer pops to home or rebuilds the admitted subtree: the loaded page and its data stay mounted, and a separate non-dismissible dialog blocks interaction.
- Playback pauses in place (position saved) when the gate locks, without tearing the page down; recovery removes only the blocker.
- Local expiry still locks without a network call. faselplus authentication/login was not touched.

## Details title

The details header is an LTR block; the title now renders LTR/left-aligned instead of being right-aligned inside an LTR column. (The request said "LTL"; this is interpreted as LTR. If RTL was intended, it is a one-line change.)

## Verification status

- `flutter analyze --no-pub`: no errors.
- Focused suites (mirror policy, media headers, search/weekly routing, mint registry, playback recovery, title redirect, subscription gate): all pass.
- Full `flutter test`: everything passes except the pre-existing `local_auth_path_test.dart` cases, which fail because Firebase/Google auth channels are unavailable in the Windows test environment (the failure message is the cloud-account error); those files and the faselplus login path were not modified.
- `flutter build windows --debug` is blocked in this environment by a missing ATL header (`atlstr.h`) for the `flutter_secure_storage_windows` plugin; that is a local VS toolchain gap, not a Dart/compile error from these changes.

## Remaining acceptance work

- Run the failing title on the user's iPhone and record source/variant status and whether position advances (signed links and cookies redacted).
- Exercise another season, anime, Asian series, TV programs and each film category; current playback evidence covers a film and a foreign-series episode.
- Native AVPlayer header forwarding is still platform-dependent; the HTTP evidence here proves the CDN accepts the new identity, not that AVFoundation sends it identically on every iOS version.

Browser captures sometimes stopped with `debugger_detached`, and inspection occasionally failed on a foreign `chrome-extension://` frame after a promotional overlay. Captures were exported locally before cleanup; missing requests after detachment are not evidence of absence. No extension was disabled to work around this.
