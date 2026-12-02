# Playback admission of nested sequences

Measured 2026-11-27 at commit 4a86637 (`origin/main`), before any change to
`mini/playback_admission.mbt`. Linux x64 orb, Moon 0.1.20261117 (eb64713),
default `moon test` target (wasm-gc). Counts are exact; no timings.

## Question

Two spellings of the same events got very different admission estimates. In
mid-November a 4-bar arpeggio written as
`note("[f4 ab4 c5 g5]*4 [f4 ab4 db5 f5]*4 ...").slow(4)` was estimated at
about 16 times the same 64 notes written as a flat 64-step sequence, and a
7-part song was refused as "Score is too large to play". Was the estimate
coarser than the query, or was the nested query really heavier?

## Method

A scratch whitebox test in `mini/` (not committed) took each source through
`compile_score(...).doc().lower().pat()` and queried it with consecutive
block-sized arcs over 4 cycles, from cycle 0 and from cycle 1,000,000. A
temporary probe in `Pat::query` (not committed) counted, per block query,
every `Pat::query` call and every event those calls returned, at every
layer. The table gives the largest block query. The estimate is
`MiniQueryWork::estimate(width)` from `PlaybackAdmission::expression`. Width
1/90 cycle is one 128-frame block at 48 kHz and 1000 BPM (the browser
default); 2/45 is the 512-frame calibration window that the admission tests use.
Both spellings produced the same events in each pair.

The same harness was also run on `af5b06a^`, the last commit before
sequences were queried through `TimeMap`.

## Results (width 1/90)

| Source | Estimated events | Estimated work | Output events | Calls | Intermediate events | Same, at `af5b06a^` |
|---|---:|---:|---:|---:|---:|---:|
| arpeggio, nested `[4 notes]*4` ×4, `.slow(4)` | 32 | 203 | 2 | 13 | 22 | 41 calls, 106 events |
| arpeggio, flat 64 steps, `.slow(4)` | 2 | 135 | 2 | 9 | 14 | 9 calls, 14 events |
| `[[60 62]*2 [64 65]*2]*4` | 8 | 55 | 2 | 17 | 22 | 29 calls, 58 events |
| same, flat 32 steps | 2 | 68 | 2 | 7 | 10 | 7 calls, 10 events |
| `s("[hh*4] [hh*4] [hh*4] [hh*4]")` | 8 | 34 | 2 | 11 | 14 | 11 calls, 38 events |
| `s("hh hh ...")`, 16 steps | 2 | 36 | 2 | 7 | 10 | 7 calls, 10 events |
| 7-part stack, nested | 102 | 725 | 11 | 74 | 131 | 151 calls, 353 events |
| 7-part stack, flat | 14 | 462 | 11 | 52 | 95 | 52 calls, 95 events |
| `note("[60 64]*8")` / flat 16 | 2 / 2 | 11 / 36 | 2 / 2 | 9 / 7 | 14 / 10 | unchanged |
| `note("60(3,8)")` / `60 ~ ~ 60 ~ ~ 60 ~` | 2 / 2 | 20 / 20 | 1 / 1 | 6 / 6 | 5 / 5 | unchanged |

At width 2/45 the estimates are the same. The nested arpeggio takes 17
calls and 22 events (77 and 202 at `af5b06a^`), and the flat one takes 9
and 14.

The 7-part stack as two 4-cycle sections of a repeating `song(...)` is
refused at both widths (`ArrangementExpansion`). The flat spelling is
accepted. The arrangement multiplies the largest section estimate (102 vs 14
events) by `parts × 2`, which pushes the nested one past 256 events.

## Findings

- The 16× gap reproduces on current main, and in the event bound only (32
  vs 2 for the arpeggio). Estimated work differs 1.5×. Events are the limit
  that refuses the song.
- At current main the nested query is not much heavier: 1.5× the calls
  plus intermediate events of the flat one (35 vs 23), with the same output.
  At `af5b06a^` it was 6.4× (147 vs 23), because `sequence` then queried
  every intersected child over its full cycle `[0,1)`.
- `af5b06a` (2026-11-24, ADR-0024) changed `sequence` to query each child
  only over the intersected piece, mapped into one child cycle. The `Slots`
  rule still estimates every slot child at width 1 aligned, as the old query
  did. Its comment, "sequence queries exactly [0,1), even for a tiny
  intersected slot", and the docs that mention "full-cycle child queries
  used by sequence" describe the old query.
- The estimator's work unit is not the calls-plus-returned-events count of
  the probe. That count also includes the wrapper layers that document lowering adds.
  At main, `note("60*200")` is estimated at 21 work, while the probe counts
  55 at width 2/45. Only the event estimate can be checked directly against the query
  (output events), which the existing admission tests do.

## Fix A: estimate each slot over its piece (on hold)

Estimating each `Slots` child over its intersected piece, at width
`min(width × n, 1)` inside one child cycle, brings the nested arpeggio to 4
estimated events against 2 flat and the 7-part stack to 22 against 14. It
leaves up to 2× per nesting level. It was implemented and then put on hold in
favour of the prototype below. The patch is not in the repository.

## Prototype: a density bound owned by `pattern`

`PatternDoc::query_bound` (prototype, `pattern/query_bound.mbt`, not
committed) summarises each document node once, independently of the query
width, as `q·w² + d·w + r` for events and for work. `d` is a peak density in
the node's own cycles. `r` is a boundary term that depends on how the query
lies on those cycles: exactly one cycle, beginning on a boundary, ending on
one, inside one cycle, or anywhere. A sequence, `rev` and `every` cut the
query at boundaries and query a child inside one child cycle per piece, so
they share one composition rule. Full pieces fold into the density, and at
most two partial pieces add their boundary terms. `fast(f)` scales the
width. Stack, jux and controls add terms. A merge multiplies the event
bounds into a fold. `.s(...)` also adds the provider queried again over the
longest event. Work counts every query call and every event a layer returns,
including the layers lowering adds (`prepend`, the source-frame capture), so
it is in the same units as the probe.

Same harness, the same commit plus the prototype. Real counts are the largest
block query on `pat()` and on the player's per-entry path, untracked and
tracked. Width 1/90:

| Source | Events: old / new / real | Work: old / new / real (`pat()`) |
|---|---:|---:|
| arpeggio, nested | 32 / 2.2 / 2 | 203 / 44.7 / 39 |
| arpeggio, flat 64 steps | 2 / 2.2 / 2 | 135 / 27.8 / 23 |
| `[[60 62]*2 [64 65]*2]*4` | 8 / 2.4 / 2 | 55 / 48.6 / 39 |
| same, flat 32 steps | 2 / 2.4 / 2 | 68 / 22.8 / 17 |
| `[[[60 62]*2]*2]*2` | 2 / 2.2 / 2 | 17 / 40.5 / 35 |
| 7-part stack, nested | 102 / 14.9 / 12 | 725 / 299 / 234 |
| 7-part stack, flat | 14 / 14.8 / 12 | 462 / 214 / 158 |
| `note("60*1000 ~")` | refused / 24.2 / 24 | refused / 206 / 175 |

Nested and flat spellings estimate the same events within 0.2, whatever the
nesting depth. Their work estimates follow the measured work, which really is
1.5–2× higher when nested.

### Soundness

1,584 rows: 39 hand-written sources covering every node mini lowers
(`every`, `jux`, `rev`, decimal `fast`/`slow`, steps and signal controls,
`fadeIn`/`fadeOut`, `.s(...)`, Euclid, weights, `?`, `gate`, chords, `/`,
bindings) at widths 1/90, 2/45, 1/3 and 3/2, plus 5 atoms × 12 transforms ×
12 transforms at 2/45 and 3/2. Each was queried block by block over 4 to 6
cycles from cycles 0, 1/7 and 1,000,000. No row was counted above its
estimate, on any of the three paths.

| Width | New worst events ratio | New worst work ratio | Old worst events ratio | Old work below counted |
|---|---:|---:|---:|---:|
| 1/90 | 2.1 | 5.4 | 32 | 20 rows |
| 2/45 | 4.5 | 5.5 | 216 | 324 rows |
| 1/3 | 3.3 | 5.6 | 21 | 20 rows |
| 3/2 | 8 | 9.8 | 81 | 292 rows |

The old estimate's work is in structural units, so its rows below the count
are not by themselves failures. One is: `.s(...)` on a long note queries the
provider again from the note's onset for every block. The old estimate
ignores that.

| Source | Accepted at main | Counted work in one block mid-note | New work bound |
|---|---|---:|---:|
| `note("60").slow(128).s("bass pad pluck sawtooth")` | yes | 2,140 | 9,306 |
| `note("60").slow(4096).s(...)` | yes | 65,564 | 295,000 |
| `note("60").slow(65536).s(...)` | yes | 1,048,604 | 4,718,679 |

The loosest work ratios at block width are this requery: the bound charges
the provider over the whole note for every fragment.

### The `.s(...)` onset requery, fixed in the query

`merge_at_onset_kernel` read a late fragment's onset value by querying the
provider over `[onset, arc.begin)`, which grows with the note. Only provider
events containing the onset are used, so it now queries
`[onset, onset + min(arc.begin − onset, arc width))`. The events it merges
are unchanged. Counted with the same probe at width 1/90 (old estimate
unchanged):

| Source | Counted work before | Counted work after | Estimated work |
|---|---:|---:|---:|
| `note("60").slow(16).s("bass pad pluck sawtooth")` | 484 | 36 | 22 |
| `note("60").slow(128).s(...)` | 3,860 | 36 | 22 |
| `note("60").slow(4096).s(...)` | 92,308 | 36 | 22 |
| `note("60").slow(65536).s(...)` | 1,777,812 | 36 | 22 |
| `note("60").slow(16).s("[bass pad]*16")` | 4,594 | 54 | 21 |

The per-block cost no longer depends on note length. The estimate's
structural units stay below the counted work here, by about 2×, as in the
other rows below the count above. That is the unit mismatch the density
bound removes, not a hole that grows. An estimate-side fix that charged the
requery (`MergeAtOnset` with a carried hold) was tried and withdrawn in
favour of this one.

### Alias DAGs

`let a1 = a0 + a0.fast(2); …` estimates 658 events at depth 8 and 1.1
million at depth 16, computed once per node. Without admission, building the
depth-24 document ran out of memory while growing a string. The bound cannot
replace the check before construction unless the document builds it as it
builds its nodes.

### Open

- Songs: the arrangement's parts formula still needs the section bound.
- Construction limits stay in mini: text, syntax nodes, nesting, Euclid steps
  and exact-time factor growth.
- The memo is keyed by node ID across referenced documents. `Runtime` nodes
  are unbounded, and mini does not lower to them.

## Investigation for ADR-0039, 2026-11-30

Throwaway code against `2efbbe0`, with the prototype bound above.

- **Query counter cost.** A private counter in `Pat::query` changed
  `sequence_600_varied_arcs` from 923 µs to 926 µs (release wasm-gc), within
  noise.
- **Time per counted unit.** 125–212 ns across four sources (release wasm-gc
  under Node on the orb, 360 blocks of 1/90). The current 65,536 work limit
  would be about 8–14 ms per block. This is not the AudioWorklet figure ADR-0039
  calibrates on.
- **Shipped sources.** All 68 (9 `examples/*.mini`, the inline sources of
  `web/live/src/examples.ts`, 29 cookbook blocks), at 1/90 with the
  arrangement multiplier, need at most 2,460 work units (`kalimba-garden`, 68
  events, a song ×3), then 2,020 (`shared-room-afterglow`) and 1,654
  (`light-orbit`); every pattern is under 450. The bound was at least the
  counted cost in every row.
- **Refusals.** Still refused with a trial limit of 8,192: `fast(100000)`,
  `60*100000`, `dense.fast(1000)`, `every(1000000, fast(100000))`,
  `jux(fast(100000))`, the same in a song section, the alias DAG at depth 8
  (658 events), a silent alias DAG at depth 16 (work 458,748), a 200-voice
  stack (402 events). Accepted: `fast(1000).slow(1000)` (2 events),
  `note("60*1000 ~")` (24 events, real 24).
- **Exact time.** `note("60").slow(1000000000).slow(1000000000)` builds,
  lowers and queries without error but returns no event at cycle 123,456,789,
  where one sounds: exact times overflow silently.
- **Query depth.** A chain of 1,000 `*1` builds and lowers, but its query
  overflows the stack; 700 still queries.
- **Projection.** `[~ 60]*128` bounds 257 events even for a query starting on
  a cycle boundary, because a sequence's density is its densest slot's.
- **Building.** With node content kept as text, the depth-24 alias DAG ran out
  of memory while building; with the composable seed (`550c970`) depth 30
  builds in under a second.

## ADR-0039 step 2: the cost each document carries, 2026-11-30

`PatternDoc::query_cost` (`a526768`), in units the query counter
(`88d67da`, extended in `a526768` to each step of a merge's fold) counts.

- **Soundness.** Random compositions of every node lowering knows (up to 14
  constructors, shared definitions, controls, signals, source frames),
  queried block by block over 2 cycles from cycles 0, 1/7 and 1,000,000 at
  widths 1/90, 2/45, 1/3, 1 and 3/2, on `pat()` and both per-entry paths.
  3,000 compositions each with seeds 7 and 12,345: no query counted more
  events or work than its bound. With fold steps counted, 3,000 more with
  seed 7: none either. The committed test runs 100.
- **A missed layer.** The first run found work 1–2 units over the bound: a
  sequence's or stack's child after siblings with buses renumbers its
  bindings in one more layer (`concat_child_buses`). The rules now count it.
- **When the cost is computed.** Computing it in every constructor slowed
  `bench/draft/edit` (release wasm-gc), the editor's per-edit rebuild:

  | Case | Before | Every constructor | First asked |
  |---|---:|---:|---:|
  | `syntax/direct` | 12.6 µs | 15.8 µs | 12.6 µs |
  | `syntax/default_example` | 121.5 µs | 196.4 µs | 116.9–120.6 µs |
  | `syntax/nested_reused` | 39.3 µs | 49.7 µs | 39.0 µs |
  | `syntax/song_4_sections` | 90.0 µs | 103.8 µs | 89.2–94.6 µs |

  A document now computes its cost the first time it is asked and keeps it.


## ADR-0039 step 3: calibration, 2026-12-01

Measured at commit 1ea267b in the orb's headless Chromium
(HeadlessChrome 159.0.8154.6, Linux x64), inside a running
`AudioContext`'s AudioWorklet, on the release wasm-gc build. No Mac or
desktop browser was measured; the owner chose the orb alone.

### Method

A scratch foreign-library package (not committed) exported a source table,
`Draft` → `prepare_playback` → `compile`, and a loop that queries the
compiled `PlaybackSnapshot` block by block over the first 32 cycles. A
scratch `pub` reader of `Pat::query`'s work counter (not committed) returned
the counted units. The worklet ran each source for at least 300 ms after two
warm-up passes, at block width 1/90 (one 128-frame block at 48 kHz and
1000 BPM) and 32/90. The two widths separate a fixed cost per block from the
marginal cost per unit. Three runs; the table gives each source's slowest.

### Time per counted unit (slowest of three runs)

| Source | Units per 1/90 block | Units per 32/90 block | Marginal ns per unit | Average ns per unit at 1/90, fixed cost included |
|---|---:|---:|---:|---:|
| `examples/light-orbit.mini` | 194 | 302 | 230 | 151 |
| `examples.ts` #26 (Euclid, `.slow(3)`) | 48 | 92 | 197 | 162 |
| `examples.ts` #25 (Euclid, `every(4, rev)`) | 16 | 75 | 170 | **234** |
| `note("60*1000 ~")` | 86 | 2499 | 170 | 177 |
| `examples.ts` #27 (Euclid, `jux(rev)`) | 38 | 164 | 159 | 189 |
| `examples/kalimba-garden.mini` | 234 | 358 | 159 | 118 |
| nested arpeggio, `.slow(4)` | 24 | 97 | 156 | 193 |
| flat arpeggio, `.slow(4)` | 15 | 65 | 157 | 196 |
| Euclid `*8`, `every(2, rev)`, `jux(fast(2))`, `degradeBy` | 167 | 3690 | 146 | 172 |
| `.s(...)` onset requery, 64 notes | 51 | 359 | 111 | 147 |
| five control merges on `60*32` | 21 | 120 | 100 | 99 |

The other 60 sources measured at most 166 ns marginal and 219 ns average.
Runs varied by up to 15% for the same source. The fixed cost of a block was 0 to 6 µs, below 1% of the budget.

The slowest time per unit, counting the fixed cost of a block, was 234 ns;
the slowest marginal time was 230 ns. With margin, **250 ns per unit**.
One third of a 2.667 ms quantum is 889 µs, so the work limit is
889 µs ÷ 250 ns = 3,555, rounded down to **3,500**.

Under Node on the orb, step 2's investigation measured 125 to 212 ns per
unit; the AudioWorklet is no faster.

### Bounds of shipped sources at width 1/90

`query_cost` of each pattern's root, or of each song section times the
arrangement multiplier (`parts × 2` when repeating), against the counted
worst block (0 to 8 cycles, from cycle 0 and 1,000; per section for songs).
"Current" is today's `MiniQueryWork` verdict.

| Source | Kind | Current | Events bound | Work bound | Counted worst block |
|---|---|---|---:|---:|---:|
| `examples/kalimba-garden.mini` | song ×3 | accepted | 68 | 2,530 | 404 per section |
| `examples/shared-room-afterglow.mini` | song ×3 | accepted | 86 | 2,378 | 390 per section |
| `examples/light-orbit.mini` | song ×3 | accepted | 86 | 2,013 | 381 per section |
| cookbook L258 | song ×3 | accepted | 50 | 979 | 216 per section |
| `examples/room-of-light.mini` | song ×3 | accepted | 37 | 848 | 157 per section |
| `examples/shared-room-comparison.mini` | song ×2 | accepted | 25 | 539 | 127 per section |
| `examples.ts` #28 | pattern | accepted | 17 | 502 | 231 |
| `examples.ts` #3 | pattern | accepted | 17 | 329 | 176 |
| `examples.ts` #20 | pattern | accepted | 13 | 279 | 135 |
| `note("60*1000 ~")` | pattern | **refused** | 25 | 233 | 175 |
| Euclid `*8`, `every`, `jux(fast(2))` | pattern | **refused** | 13 | 380 | 238 |
| nested arpeggio, `.slow(4)` | pattern | accepted | 3 | 54 | 35 |
| flat arpeggio, `.slow(4)` | pattern | accepted | 3 | 33 | 23 |

The other 58 sources have work bounds of 13 to 256 and event bounds of 3
to 15. Every source fits 3,500 work and 256 events; the largest,
kalimba-garden, uses 72% of the work limit. No bound was below its counted
worst block. The nested and flat arpeggios differ by 1.6× in work and not at
all in events.

### Depth and exact-time growth

`Pat::query` now also records how many calls are open at once and the
largest numerator or denominator of any queried time. The property test
compares them with `query_cost`'s depth and magnitude. A query's own size is
its times over their common denominator, plus one cycle: `rev` reflects
`[c, c + 1/90)` to `[c + 89/90, c + 1)` in the same cycle, which adds up to
one denominator to the numerator, not a factor.

The first sweep found one wrong rule. `merge_at_onset` requeries the provider
from an onset its left side computed, and the provider's maps grow that time
again, so the growths multiply; the rule had taken their maximum. With the
product, 100 cases and 3,000 more (seeds 7 and 12,345) hold for events,
work, depth and magnitude. Depth held everywhere from the start.

The counters cost no measurable query time: `bench/exact_origin/query` and
`bench/jux/query` (release wasm-gc) moved by 0 to 10% between runs either
way, the same as the spread between runs without them.

## ADR-0039 steps 4 and 5: after the switch, 2026-12-01

Admission now reads `query_cost`, with the work limit of 3,500. The same
scratch harness as the first table, with each source's `query_cost` against
the counted worst block (calls plus returned events plus fold steps) over 4
cycles from cycle 0 and from cycle 1,000,000. Every pair produced the same
events.

| Source | Events bound, 1/90 | Work bound, 1/90 | Counted worst work, 1/90 | Work bound, 2/45 | Counted worst work, 2/45 |
|---|---:|---:|---:|---:|---:|
| arpeggio, nested `[4 notes]*4` ×4, `.slow(4)` | 3 | 51 | 35 | 60 | 39 |
| arpeggio, flat 64 steps, `.slow(4)` | 3 | 29 | 23 | 35 | 23 |
| `[[60 62]*2 [64 65]*2]*4` | 3 | 55 | 39 | 78 | 52 |
| same, flat 32 steps | 3 | 25 | 17 | 34 | 24 |
| `s("[hh*4] [hh*4] [hh*4] [hh*4]")` | 3 | 31 | 25 | 37 | 25 |
| `s(...)`, flat 16 steps | 3 | 23 | 17 | 28 | 17 |
| 7-part stack, nested | 15 | 339 | 205 | 386 | 234 |
| 7-part stack, flat | 15 | 237 | 147 | 271 | 158 |

The old estimate gave the nested arpeggio 32 events against 2; both now get
3. The nested spellings' work bounds are 1.3 to 2.3 times the flat ones',
and their counted work is 1.4 to 2.3 times: the remaining difference is real
query work, since each slot of a nested sequence is one more query call.

The repeating 7-part song (two 4-cycle sections) is accepted at both widths.
Still refused at 2/45: `fast(100000)`, `60*100000`, `dense.fast(1000)`,
`every(1000000, fast(100000))`, `jux(fast(100000))`, and, at 1/90, a 40-level
alias DAG (`stack(a, a.fast(2))` at each level). A chain of 420 `rev()`
definitions is refused for depth without exhausting the stack.
`note("60*1000 ~")` is accepted.

The notation projection bounds only the work, depth and growth of its one
`[0, span)` query; the editor counts the events it returns. A first version
also compared the event bound with 256, which refused two notations the live
editor tests edit: 85 `C` chords (255 events, bound 258) and a note layer
whose weights total 256 (17 events, bound 257). Across every notation literal
in the shipped sources, the projection's work bound is 1.1 to 3.7 times its
counted work (largest bound 828). Near the limit:

| Notation | Events | Work bound | Counted work | Projected |
|---|---:|---:|---:|---|
| `chord("C" ×85)` | 255 | 3,357 | 2,468 | yes |
| 15 × `C4@16`, `D4@15 E4` | 17 | 2,316 | 122 | yes |
| `[0 60]*128` (rest probe of `[~ 60]*128`) | 256 | 2,832 | 2,309 | yes, 128 + 128 |
| `chord("Cmaj7" ×64)` | 256 | 3,318 | 2,435 | yes |
| `[[c4 e4] [g4 b4]]*64` | 256 | 3,990 | 3,077 | no, work |
| `[[[[[[c4 e4] g4] b4] d5] f5] a5]*36` | 252 | 66,646 | 4,073 | no, work |

The last two are refused for work although they return at most 256 events:
deeply nested notation near the event limit costs more than one block's
work, and the slot rule overcounts it.
