# Tracked and untracked entries: render-path allocation audit

Measured 2026-11-25 in the Linux x64 orb with Node v24.14.1 and Moon
0.1.20261117 (eb64713, moonc 0.10.21), release wasm-gc browser build.
Baseline `0cc23b4`; stage 1 `f2508ce`; stage 2 `d55e1e8` (ADR-0028).

## Method

[`scripts/audit-player-source-allocations.mjs`](../../scripts/audit-player-source-allocations.mjs)
prepares four inputs, plays each through the browser Player exports at 48 kHz /
128 frames, and drains the onset rows each block as the Worklet ring does.
Setup, the update, and 375 warm-up blocks are excluded; 3,000 blocks are counted
with onset observation off and on. Each case also runs uninstrumented: every
sample matched. Counts are executed `struct.new*` / `array.new*` instructions,
the method of the
[2026-11-24 audit](2026-11-19-signal-observation-allocations.md#method).

| Case | Input |
|---|---|
| tracked pattern | Draft preparation of `bpm(240); $: note("C2*8 E2 G2*3").s("bass")` and `$: s("bd*4 sd hh*8")` |
| tracked song | Draft preparation of a two-section `song(...)` of `note` and `s` parts |
| untracked pattern, song | the same two sources as `{ schema: 1, kind: "text", text }` |

```sh
NEW_MOON_MOD=0 moon build browser --target wasm-gc --release
NEW_MOON_MOD=0 moon build browser_authoring --target js --release
moon-wasm-opt _build/wasm-gc/release/build/browser/browser.wasm --all-features -S -o /tmp/folded.wat
python3 scripts/instrument-wasm-allocations.py /tmp/folded.wat /tmp/counted.wat
moon-wasm-opt /tmp/counted.wat --all-features -o /tmp/counted.wasm
node --experimental-wasm-custom-descriptors scripts/audit-player-source-allocations.mjs \
  /tmp/counted.wasm _build/wasm-gc/release/build/browser/browser.wasm \
  _build/js/release/build/browser_authoring/browser_authoring.js
```

`web/live/src/generated/authoring.js` was stale on this checkout (it did not know
`.s`), so the authoring build above stands in for it.

## Results

Constructions over 3,000 blocks; onset observation on and off gave the same
count in every case. Rows, onset fields and the PCM hash were identical across
all three builds for all eight runs.

| Case | Baseline | Stage 1 | Stage 2 |
|---|---:|---:|---:|
| tracked pattern | 984,152 | 984,152 | 984,152 |
| tracked song | 372,674 | 372,674 | 368,924 |
| untracked pattern | 984,152 | 984,152 | 984,152 |
| untracked song | 354,235 | 354,235 | 350,485 |

Stage 1 first measured two typed variants of the source facts before it settled
on holding the existing `EventWithOrigin`:

| Variant | Tracked pattern | Tracked song |
|---|---:|---:|
| `Option` fields in a `TrackedSource` struct | +12,304 (+1.25%) | +3,844 (+1.03%) |
| source-info enum with one variant per shape | +6,152 (+0.63%) | +1,922 (+0.52%) |

A reference-typed `Option` is a nullable pointer and costs nothing; an enum
payload or a struct is one construction per tracked event.

The song drop in stage 2 is unexplained. `alloc:$N` site numbers are function
indices that shift between builds, so per-site counts cannot be compared across
builds to name it.

Tracked and untracked patterns construct the same number of objects at the
baseline.

## Playback view (ADR-0031)

2026-11-27, `a197a31` (main) against the ADR-0031 branch, same method and
cases. PCM hashes and onset rows are identical in every case; onset
observation does not change the counts.

| Case | main | ADR-0031 | Change |
|---|---:|---:|---:|
| tracked pattern | 984,152 | 981,152 | −3,000 (−0.30%) |
| tracked song | 368,924 | 358,705 | −10,219 (−2.77%) |
| untracked pattern | 984,152 | 981,152 | −3,000 (−0.30%) |
| untracked song | 350,485 | 358,705 | +8,220 (+2.35%) |

The first version passed a lambda to `PlaybackPattern::query_for_entry` on
every query: one closure per entry query (+6,000 for patterns; main's lambda
went to `Array::map` and was inlined). `query_for_entry` now takes the
query's `Placement` as an argument and a mapper built once per entry — a
named function for patterns, one closure per song entry — so a query
constructs no closure. Tracked songs drop because each entry's view and
section placement are built once, not sliced per query. With one query path,
segment splitting is no longer generic over a query callback, which removes
one construction per block (−3,000). Untracked songs
now play the same path as tracked ones and construct the same count: their
sections are untracked snapshots, whose events are built with their node
paths and placed twice (section, then playback origin), where main queried a
bare `Pat` occurrence body and shifted it once.

## Limits

Constructions only, not bytes. One run per build; the counts are deterministic.
The baseline render path is not allocation-free (pattern queries and event
dispatch construct objects every block), so this audit shows no growth, not
none.

## Follow-up 2026-12-02: note onsets (#349 step 2)

Same audits, base `51bdbe4`, change `4c7f556`. `BoundVoicePool::note_on`
writes each binding and starts each follower in place, without the closures
that read onset values, a boxed `Double?` per binding, or a `VoiceFollower`
per followed key. PCM, onset rows and signal rows are identical in every case.

| Case | Base | Change |
|---|---|---|
| source tracked/text pattern (200 onsets) | 1,260,432 | 1,259,936 |
| source tracked/text song (52 onsets) | 455,682 | 455,574 |
| signal pattern | 769,654 | 769,110 |
| signal song | 328,472 | 328,380 |
| signal sine / cosine | 387,135 | 386,975 |

Remaining per-onset constructions on the voice path, from a named-site build:
`VoiceHandle::from_parts`, one per onset because `note_on` returns
`VoiceHandle?` (#349 step 9), and the closure `Controls::reader` builds per
followed key, plus `place_signal` for placed events, which come from the
per-event `Controls` rather than from `note_on`.
