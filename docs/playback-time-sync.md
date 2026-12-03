# Playback time sync — balanced local-first design

Scope: how the app records *where the viewer stopped* in an episode or film, how
that time reaches Firestore, and why the write/read volume dropped by roughly an
order of magnitude without losing the saved time.

Evidence date: 3 Dec 2026. Code: `lib/services/resume_store.dart`,
`lib/services/playback_sync_queue.dart`, `lib/services/playback_sync_policy.dart`,
`lib/services/cloud_account.dart`, `lib/features/player/video_player_page.dart`.

---

## 1. What the old flow did

```
player tick → ResumeStore.save()  (every ~15 s, plus a 30 s timer)
   └─ writes the whole resume map to preferences      (local, fast)
   └─ CloudAccount.scheduleDataSync()
         └─ 4 s debounce → syncNow()
               └─ min gap 60 s → firestore.runTransaction
                     └─ 1 document read + 1 document write
```

Measured consequences while watching:

| cost | rate |
| --- | --- |
| local preferences write | ~240–360 / hour |
| cloud **write** (document) | 60 / hour (gap-limited) |
| cloud **read** (transaction `get`) | 60 / hour |
| extra read+write on every foreground | 1 + 1 (hydration always scheduled a sync, even when nothing changed) |
| write for a title watched less than 5 minutes | same as above, no value |

The write itself was not the only problem: the transaction has to read the
document before merging, so **every write also cost a read**, and the free tier
counts them separately (20k writes / 50k reads per day). 100 daily viewers
watching two hours each would approach 12,000 writes/day for no user-visible
benefit — the local record already had the exact time.

## 2. What changed

Three rules, all enforced in code:

1. **Local first, always.** Every position save (≈ every 15 s, and on every
   event) goes to `ResumeStore` (preferences) and then into a small durable
   *upload queue* record (`playback_sync_pending_v1`, a file in the app sandbox).
   No network in this path.
2. **The cloud is written on events, not on a timer.** Pause, leaving the
   player, app to background, end of episode, autoplay transition, subscription
   lock — those are the moments a write is spent. Progress ticks never touch
   Firestore.
3. **Nothing before five minutes.** `PlaybackSyncPolicy.watchedFloor` keeps the
   first five minutes local-only; the queue is simply empty, so an event at 3:40
   costs zero cloud operations.

### Tuning constants (`playback_sync_policy.dart`)

| constant | value | why |
| --- | --- | --- |
| `watchedFloor` | 5 min | short watches are rewind-heavy and not worth a cross-device record |
| `checkpoint` | 10 min | safety refresh for very long continuous playback (a 2 h film with no pause still gets ~12 writes instead of 120) |
| `minGap` | 60 s | two normal writes are never closer than this |
| `forcedFloor` | 20 s | pause-then-exit folds into one forced write |

### The queue contract

* `ResumeStore.save()` appends to the queue when the position passed the floor.
  `remove()` / `markFinished()` / `unmarkFinished()` queue their markers
  immediately — explicit user actions always sync.
* A successful cloud transaction clears **exactly** the entries it captured
  (`clearUpTo(seq)`), and the queue record is deleted once empty. A save that
  lands while the transaction is running keeps a higher sequence and survives
  for the next write.
* A corrupt or missing queue is disposable: the source of truth is
  `ResumeStore`, and the next save rebuilds the pending record. Installs that
  predate the queue are seeded once (`playback_queue_seeded_v1`).
* `ResumeStore.clear()` (account switch / local reset) clears the queue too, so
  the previous account's titles cannot be uploaded to the next account.

### The sync contract (`cloud_account.dart`)

* `syncNow()` spends nothing when the queue is empty and the watchlist did not
  change — a foreground, a re-render, or a hydration that restored the same data
  returns before the transaction. This is the fix for the old
  "read+write on every foreground".
* Before the transaction, the queue sequence is captured; after it, only
  `seq <= captured` is cleared.
* The merged lists are compared with the remote lists (order-insensitive, on the
  parsed entry). If they are already equal the document is **not written** and
  only the queue is cleared.
* One transaction at a time (`_syncInFlight`); a second request is folded into a
  single follow-up.
* Failures back off 60 s → 2 min → 5 min → 10 min instead of retrying every
  minute forever; the queue survives, so the next foreground or launch retries.

## 3. Operation budget (per viewer)

Assumptions: one 45-minute episode or one 2-hour film, normal playback.

| scenario | old writes+reads | new writes+reads |
| --- | --- | --- |
| 45-min episode | 45 × 2 = 90 | 4 checkpoints + exit ≈ 10 |
| 2-hour film | 120 × 2 = 240 | 12 checkpoints + exit ≈ 26 |
| title stopped after 4 min | ~4 × 2 = 8 | 0 |
| app foregrounded, nothing watched | 1 read + 1 write | 1 read + 0 writes |
| pause / resume repeatedly | one write per minute | one write per 60 s at most, forced events folded by 20 s |

Daily estimate at 100 viewers × 2 h: **≈ 2,600 operations** instead of
**≈ 24,000** (and writes specifically 1,300 instead of 12,000).

## 4. Coverage — every way a playback session ends

| case | local save | cloud upload |
| --- | --- | --- |
| back button / swipe back / page pop | `dispose()` saves before teardown | forced, immediate (20 s floor) |
| app to background, screen lock, phone call | lifecycle `inactive/paused/detached` saves | forced, immediate |
| leaving the player without pausing | dispose path above | forced |
| pause | event saves | coalesced (4 s debounce, 60 s gap) |
| seek / rewind / forward | next tick (≤15 s) and unthrottled on any event | rides with the next event |
| end of episode, no autoplay | `_onVideoEnded` saves | forced |
| autoplay to next episode | saves before replacement; queue survives | forced on old page dispose |
| player error / stream or quality change | controller teardown saves | the event path runs on exit |
| subscription lock while playing | `_onSubscriptionBlocked` saves | forced |
| replay chosen near the end | `remove()` writes a removal marker | forced |
| finished (97 % watched, or the stream reached its end) | `markFinished` stores the final position and moves it to the finished list | queued + scheduled immediately |
| re-opening a finished title | — | local `finishedEntryFor` drives the «إكمال / من البداية» prompt; the stored final position is resumed on «إكمال» |
| force-quit from the app switcher | last lifecycle save, then local record | queue survives, pushed on next launch |
| OS kill / crash / battery dead | last local save is at most ~15 s old; queue record was written with it | pushed on next launch (hydration read + one write) |
| offline the whole session | local + queue | retried with backoff, then on next launch/foreground |
| very long continuous play | every ~15 s | 10-minute safety checkpoint |
| same title on two devices | — | per-entry newest `updatedAt` wins inside the transaction (unchanged) |
| account switch | `ResumeStore.clear()` clears the queue | old pending data is discarded, never cross-uploaded |
| upgrade from a build without the queue | existing entries | seeded once, one write |

## 5. Guarantees and limits

Guaranteed:

* the position is written locally at most ~15 s behind real playback, in the
  same preferences store the UI already reads;
* the upload queue is written with that save, so a process death does not
  discard the intent to sync;
* a successful sync clears only what the cloud accepted;
* no cloud read or write is spent while the queue is empty;
* no upload is scheduled for a watch shorter than five minutes (an unrelated
  sync, such as a watchlist edit, still mirrors the whole local store).

Limits (unchanged by this work):

* cross-device conflict resolution still uses the device clock (`updatedAt`);
  a device with a badly wrong clock can win or lose a merge. Both devices must
  be within normal clock drift for the newest position to win.
* if iOS suspends the app before the queue write or the transaction completes,
  the cloud copy stays behind until the next launch — the local record is never
  lost, only the cross-device freshness.
* `widget.isLocalPage` (downloads playback) intentionally does not record
  progress.
* rewinding below the five-minute floor after a longer watch updates the local
  record but is not queued on its own; the next save past the floor (or any
  explicit action) uploads the current local store.

## 6. Tests

* `test/playback_sync_policy_test.dart` — floor, checkpoint, gaps.
* `test/playback_sync_queue_test.dart` — persistence, restart, clear-up-to,
  concurrent save during a sync, corrupt record, clearing keeps the sequence.
* `test/resume_cloud_queue_test.dart` — nothing queued under five minutes,
  queue on crossing, removal and finished markers, store clear clears queue.
* `test/resume_store_test.dart`, `test/local_list_history_test.dart` — the local
  behaviour is unchanged.
