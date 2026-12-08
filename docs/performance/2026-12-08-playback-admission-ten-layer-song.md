# Playback admission of a ten-layer song section (Issue #383)

Measured 2026-12-08 against commit `928a921` (`origin/main`), default `moon test`
target (wasm, debug build with `query_probe_debug.mbt` work counter). Counts
are exact; no timings.

## Question

Why did playback admission refuse a 6-section, 40-cycle song (108 BPM,
non-overlapping parts) when an 11th layer (`stab`) was added to its `drift` and
`aurora` sections (#374, #383), and where did the event / work / depth /
magnitude budget actually go?

## Method

A scratch whitebox test in `mini/` evaluated the exact 6-section song from #374
(10-layer accepted baseline, 11-layer variant with `stab`, 11-layer variant
with `stab` + chord-following bass `sub_chords`, and a 12-layer variant adding
`hats16 = s("[hh*16]?").gain("0.1 0.04 0.07 0.03").gate(0.5)`). Each layer and
section was queried block-by-block at width `1/90` (one 128-frame block at
48 kHz and 1000 BPM, the browser default) over 4 cycles from cycle `0` and
`1/7` using `Pat::query`'s debug work counter (`query_work` = calls + returned
events + merge fold steps), and compared against `PatternDoc::query_cost(1/90)`
and `admit_arrangement`'s refusal diagnostic (#374 / PR #482).

## Baseline measurements (commit `928a921`, width `1/90`)

### Per-layer cost

| Layer | Est. events | Real events | Est. work | Real work | Work ratio | Depth |
|---|---:|---:|---:|---:|---:|---:|
| `pad` (`chord("Bm9 ...").slow(8).s("pad")...`) | 10 | 9 | 490 | 253 | 1.94× | 19 |
| `stab` (`chord("~ Bm9@3 ...").slow(8).s("pluck")...`) | 10 | 5 | 458 | 162 | 2.83× | 18 |
| `stab_lfo` (`chord("~ Bm9 ~ ~").s("pluck").lpf(saw...)`) | 10 | 5 | 451 | 146 | 3.09× | 16 |
| `beat` (`stack(kick, hats, clap, dust)`) | 8 | 5 | 170 | 92 | 1.84× | 13 |
| `grain` (`note("F#4*8").s("piano_c4")...degradeBy(0.4)`) | 2 | 2 | 112 | 65 | 1.73× | 14 |
| `mb` (`note("B4 ... [A4 C#5] ...").s("mbira_b4")...`) | 2 | 2 | 109 | 56 | 1.94× | 14 |
| `mb2` (`note("F#5 ~ ...").s("mbira_fs5").slow(2)...`) | 2 | 2 | 96 | 61 | 1.57× | 13 |
| `sub_chords` (chord-following bass, `.slow(4).s("bass")`) | 2 | 2 | 90 | 58 | 1.55× | 12 |
| `keys` (`note("F#5@3 ...").slow(4).s("piano_c4")...`) | 2 | 2 | 90 | 58 | 1.55× | 12 |
| `sub` (one-note pedal bass, `.s("bass")`) | 2 | 2 | 84 | 52 | 1.61× | 10 |
| `ping` | 2 | 1 | 52 | 23 | 2.25× | 12 |
| `swell` | 2 | 1 | 48 | 23 | 2.10× | 12 |
| `hats16` (`s("[hh*16]?").gain(...).gate(0.5)`) | 2 | 1 | 41 | 29 | 1.42× | 11 |

### Per-section cost and arrangement admission (baseline)

| Section | Est. events | Real events | Est. work | Real work | Work ratio | Baseline arrangement work (`×3` / `×6` repeat) |
|---|---:|---:|---:|---:|---:|---:|
| `ice` (3 layers) | 14 | 9 | 635 | 295 | 2.15× | 1,905 / 3,810 |
| `thaw` (4 layers) | 16 | 13 | 820 | 419 | 1.96× | 2,460 / 4,920 |
| `drift` (8 layers) | 25 | 18 | 1,024 | 539 | 1.90× | 3,072 / 6,144 |
| `drift + stab` (9 layers) | 35 | 20 | 1,513 | 617 | 2.45× | 4,539 / 9,078 |
| `void` (5 layers) | 18 | 12 | 850 | 407 | 2.09× | 2,550 / 5,100 |
| `aurora` (10 layers) | 29 | 21 | 1,239 | 651 | 1.90× | **3,834** (1.1×, refused) / **7,668** (2.2×) |
| `aurora + stab` (11 layers) | 39 | 23 | 1,727 | 744 | 2.32× | **5,332** (1.5×, refused) / **10,663** (3.0×) |
| `aurora + stab + sub_chords` (11 layers) | 39 | 23 | 1,733 | 750 | 2.31× | **5,350** (1.5×, refused) / **10,700** (3.1×) |

### Findings

1. **Work** (limit `3,500`) — not events (limit `256`), depth (`64`), or magnitude (`1e7`) — was the refusing bound. At `aurora + stab + sub_chords`, real counted work was only **750** (21% of the 3,500 budget) and real events were **23** (9% of 256), yet admission estimated **5,350** (7.1× real work) non-repeating and **10,663** (14.2× real work) repeating.
2. **Constant-provider `MergeValues` (`.s("pad")`, `.s("pluck")`, etc.) dominated both real and estimated work.** `pad` (490) and `stab` (458) accounted for 55% of `aurora + stab`. Incrementally, `.s("pad")` alone jumped `pad` from `151` to `335` work (+184 units) because `PatternDoc::merge_values` lowered every `.s(...)` through `merge_at_onset_kernel`, querying a 4-layer provider pattern over `arc` and re-querying it at every sustained chord note's onset even when the voice is a single constant `Atom` or `Pure`.
3. **`Sequence` / `WeightedSequence` / `Stack` / `Jux` over-counted bus-shifting layers.** `pattern_node_cost` charged `.layers(1)` for `concat_child_buses` / `shift_buses` on every child even when `CompiledPattern::shift_buses` is a no-op (`offset == 0 || self.buses.is_empty()`), adding ~40 work to every plain `chord(...)` and ~10–15 work per plain sequence.
4. **`admit_arrangement` applied a `3×` (non-repeating) / `6×` (repeating) worst-section multiplier.** For non-overlapping 4–8 cycle sections at block width `1/90`, a block can intersect at most 2 adjacent occurrences (`void + aurora` or `aurora + north`), never 3 copies of `aurora` (nor 6 when repeating).

## Changes and post-fix measurements (width `1/90`)

1. **Constant-provider fast path in `PatternDoc::merge_values`** (`pattern/control.mbt`, `pattern/pattern_doc.mbt`): detect `Pure` / `Atom` (including through `Reference`) and lower via `map_at_onset_kernel` (single layer, identical events and entry signature, zero provider queries or onset re-queries) with cost `child.layers(1)`.
2. **Track `has_buses` on `NodeCost`** (`pattern/query_cost.mbt`, `pattern/time_map.mbt`, `pattern/pattern_doc.mbt`): only charge the `shift_buses` layer in `Sequence`, `WeightedSequence`, `Stack`, and `Jux` when `CompiledPattern::shift_buses` actually runs (`earlier_buses && child.has_buses`).
3. **Exact `Rational` sliding-window sweep in `admit_arrangement`** (`mini/playback_admission.mbt`): compute the exact worst-case simultaneous `events` and `work` over all `[t, t + window_span)` (including wrap-around `[start + duration, end_ + duration)` for repeating songs when `window_span < duration`, and `ceil(width / duration) + 1` full repetitions when `window_span >= duration`), with overflow-safe fallback and per-section peak attribution.

| Section | Est. work (before → after) | Real work (before → after) | Post-fix ratio | Arrangement peak work (`void + aurora`, non-rep & repeat) | Verdict (`1/90` & `2/45`) |
|---|---:|---:|---:|---:|---|
| `ice` (3 layers) | 635 → 411 | 295 → 230 | 1.79× | — | — |
| `thaw` (4 layers) | 820 → 503 | 419 → 308 | 1.63× | — | — |
| `drift` (8 layers) | 1,024 → 647 | 539 → 405 | 1.60× | — | — |
| `drift + stab` (9 layers) | 1,513 → 930 | 617 → 451 | 2.06× | — | — |
| `void` (5 layers) | 850 → 533 | 407 → 304 | 1.75× | — | — |
| `aurora` (10 layers) | 1,239 → 769 | 651 → 479 | 1.61× | ~1,302 (37% of 3,500) | **Accepted** |
| `aurora + stab` (11 layers) | 1,727 → 1,052 | 744 → 532 | 1.98× | ~1,585 (45% of 3,500) | **Accepted** |
| `aurora + stab + sub_chords` (11 layers) | 1,733 → 1,058 | 750 → 538 | 1.97× | ~1,591 (45% of 3,500) | **Accepted** |
| `aurora + stab + sub_chords + hats16` (12 layers) | 1,781 → 1,106 | 782 → 560 | 1.98× | ~1,639 (47% of 3,500) | **Accepted** |
| `north` (4 layers + `fadeOut`) | 844 → 523 | 422 → 318 | 1.64× | — | — |

The admission limits (`3,500` work, `256` events, `64` depth, `1e7` magnitude)
were not raised. Real counted work on `aurora + stab + sub_chords` dropped by
28% (`750 → 538`), estimated section work dropped by 39% (`1,733 → 1,058`), and
the arrangement peak dropped from `5,350` (non-repeating) / `10,700`
(repeating) to `~1,591` (45% of budget in both non-repeating and repeating
forms).
