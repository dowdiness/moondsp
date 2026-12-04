# Player render allocations when nothing plays (#371 step 1)

Measured 2026-12-03 in the Linux x64 orb with Node v24 and Moon 0.1.20261117
(moonc 0.10.21), release wasm-gc. Baseline `origin/main`
[`3b91878`](https://github.com/dowdiness/moondsp/commit/3b9187873e0055b4548dcbe667b690b331e2795a);
remeasured 2026-12-04 after rebasing onto
[`9745871`](https://github.com/dowdiness/moondsp/commit/9745871), where every
PCM hash below is unchanged.

## Finding

Every block the Player rendered while Playing or Ended constructed at least 31
Wasm GC objects, even when it queried no events: the transport's `raise`
results and immutable `Clock` copies, `BlockFrame`, `PerformanceTime`, the
block's `Rational` positions and `TimeSpan`, a rebuilt `PlaybackRun`, the
settled entry array and an empty query result. None was needed to render.

The transport `Clock` advances in place, reports overflow as a typed
`TransportError?` without moving, and reads its position through scalars.
Tempo plans and starts hold copies, which `assign` writes back field by field.
The scheduler advances its one clock before rendering a block and
renders the block behind it on the same affine segment. An onset that ceil
rounds to the next block's first sample is carried there as the event itself,
instead of keeping the whole previous query and a second clock. Playback
settles entries in place, and a `PlaybackState` that can play nothing from now
on (nothing queued, no repetition, only skipped entries left) is neither
committed nor queried.

## Method

[`scripts/check-render-allocations.sh`](../../scripts/check-render-allocations.sh)
now also runs [`scripts/player_allocations`](../../scripts/player_allocations/main.mbt):
it prepares a Player with onset and signal observers on, warms it up, resets
the construction counters and renders 1,000 blocks at 48 kHz / 128 frames,
which must construct nothing. An uninstrumented build must return the same
output. CI runs it.

| Case | `main` | This change |
|---|---:|---:|
| Playing `s("~")` | 31,000 | 0 |
| Ended, after a song's release and reverb tails | 31,000 | 0 |
| Empty | 0 | 0 |
| Paused | 0 | 0 |

[`scripts/audit-player-source-allocations.mjs`](../../scripts/audit-player-source-allocations.mjs),
with the method of the [2026-11-25 audit](2026-11-25-tracked-untracked-entry-allocations.md#method),
over 3,000 blocks after 375 warm-up blocks. PCM hashes, onset rows and onset
fields are identical to `main` in all eight runs; onset observation does not
change the counts.

| Case | `main` | This change | Change |
|---|---:|---:|---:|
| tracked and text pattern | 989,232 | 869,520 | −119,712 (−39.9 per block) |
| tracked and text song | 357,982 | 249,255 | −108,727 (−36.2 per block) |

The song ends near block 2,250 of this window, so about 1,125 of its blocks
were the 31-construction floor and now construct nothing. Playing blocks drop
by more than the floor because checked transport arithmetic no longer
constructs a result for each onset's sample, carried onsets are no longer
converted again on a second clock, and each block compares the clock with
the song's end instead of converting the end to a sample.

## Limits

- Playing blocks that query events still construct about 290 (pattern) and
  roughly 140 (song) objects each: pattern queries return fresh arrays and
  `Rational` structs. #371 step 2 replaces them with writes into a
  pre-allocated buffer.
- A pattern whose entries exist but produce no onsets, such as `s("~ bd")`
  on its silent half, still queries and so still constructs.
- No CPU time was measured.
