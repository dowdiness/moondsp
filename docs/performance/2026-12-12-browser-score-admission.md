# Browser score admission before the worker migration

On `9ad4cfb986dd33710e7387a447784b53f31a7b8c`, even the fastest of three
Light Orbit restarts took 10.14 ms against a 2.67 ms block. The largest
accepted example below spent about 12 seconds in `playable_within` alone.
The query limit does not bound construction. See [#570](https://github.com/dowdiness/moondsp/issues/570)
and [Plan 002](../../plans/002-browser-score-admission.md).

## Reproduce without stalling a live audio thread

Linux x86-64 orb, Node 26.13.1, Moon 0.1.20261207 (454d7df), release
wasm-gc, 48 kHz, 128 frames. Run from the repository root:

```bash
NEW_MOON_MOD=0 moon build --target wasm-gc --release
node scripts/score_admission/measure.mjs
MOONDSP_VIRTUAL_AUDIO=1 npm --prefix web/live test -- score-arena --workers=1
NEW_MOON_MOD=0 npx playwright test scheduler-probe playback-controller --workers=1
```

The [generators and driver](../../scripts/score_admission/measure.mjs) emit
one JSON row per trial. The [stage probe](../../scripts/score_admission/main.mbt)
creates a fresh standard Player before timing. Separately, a production
browser.wasm instance per case receives three successive schema-2 inputs.
`push` times the JS-to-Wasm character calls. `restart` times the complete
`player_restart_input` call, including decode and adoption, excluding push.
`render` is the mean per block over 375 blocks after 64 warmup blocks, without
sample uploads or output copying. These Node timings omit MessagePort delivery,
the audio device and browser scheduling. They are not worklet deadlines.

Times in ms, medians of three trials without admission warmup. Brackets give
the restart range. A dash means the stage did not run.

| Input | Characters | Push | Restart [min, max] | Render | Result |
|---|---:|---:|---:|---:|---|
| [Light Orbit](../../examples/light-orbit.mini) with `bpm(120);` | 2131 | 0.293 | 23.38 [10.14, 32.98] | 0.098 | accepted |
| doubling 6 | 97 | 0.037 | 2.27 [2.22, 2.98] | 0.235 | accepted |
| doubling 7 | 110 | 0.041 | 0.38 [0.30, 0.84] | – | query work 7587 > 3500 |
| wide 3900 × 88 | 8010 | 3.737 | 9470.60 [8721.44, 9895.34] | 0.326 | accepted |
| outer 3966 × 114 | 8191 | 4.054 | 12319.98 [11485.68, 14205.68] | 0.384 | accepted |
| outer 3965 × 115 | 8191 | 3.990 | 83.19 [71.92, 98.38] | – | query work 3520 > 3500 |
| outer 3966 × 115 | 8193 | 0.371 | 0.07 [0.07, 0.08] | – | source length > 8192 |

The original 115-reference generator removes one value to stay within the
source envelope. Keeping both cases distinguishes the two refusals. The
separate probe reports `stages` in this order; do not add them to restart.

| Input | text | playable_within | from_mini | cue | start |
|---|---:|---:|---:|---:|---:|
| Light Orbit | 1.038 | 8.732 | 0.351 | 0.003 | 0.035 |
| doubling 6 | 0.125 | 2.005 | 0.005 | 0.001 | 0.032 |
| doubling 7 | 0.081 | 0.231 | – | – | – |
| wide | 1.942 | 8321.764 | 0.008 | 0.002 | 0.041 |
| outer 114 | 1.475 | 12153.268 | 0.009 | 0.002 | 0.048 |
| outer 115 | 3.208 | 72.800 | – | – | – |

## Phase 2: construction refusals avoid the largest expansions

On the working tree based on `26bdf56a`, the driver above keeps the original
inputs but expects `wide` and `outer114` to fail with `ConstructionWork`.
The original rows describe the earlier revision. The new rows are medians of
three runs in the same release Node harness. All 11 unmodified `examples/*.mini`
files passed both the stage probe and browser Wasm restart and rendered blocks.

| Input | `playable_within` (ms) | Restart (ms) | Result |
|---|---:|---:|---|
| Light Orbit with `bpm(120);` | 12.08 | 18.48 | accepted |
| doubling 6 | 1.88 | 2.22 | accepted |
| doubling 7 | 0.27 | 0.36 | query work |
| wide 3900 × 88 | 74.23 | 77.71 | construction, offset 7828 |
| outer 3966 × 114 | 84.22 | 87.80 | construction, offset 7946 |
| outer 3965 × 115 | 71.38 | 77.74 | query work |
| outer 3966 × 115 | – | 0.07 | length |
| outer 250 × 63 | 91.09 | 112.65 | accepted |
| outer 251 × 63 | 1.67 | 2.00 | construction, offset 516 |

The first provisional 16,384-unit allowance counted document construction and
context-specific expansion. For `outer(n,k)`, the literal costs n + 3, its
references cost k and the stack and slow cost 2. Expansion costs
`k × (n + 4) + 2`. The two boundary inputs cost 16,322 and 16,386. This bounds
logical work, not elapsed time. In particular, rejecting a previously accepted
input is not a speedup for the same music. Neither the accepted 250 × 63 case
nor the rejected 3966 × 114 case fits a render quantum. The parser still builds
documents before lowering; the worker and bounded image writer are still needed.

## Shared branch IDs stop amplifying names

Run `node scripts/score_admission/measure.mjs --branch-ids` after the release
build. An unused definition applies `.jux(rev())` ten times to a named reference.
The played score is always `note("60")`. Spaces keep the input at 2,220 UTF-16
units. All cases were accepted. The driver alternates width order for nine
trials. These are median `playable_within` times after dropping the first two
trials per width. The last column reruns the same probe after separating
resolution from document construction. All declarations still resolve, but
the unused branch no longer builds a document.

| Name length | Embedded twice (ms) | Shared range (ms) | Reachable only (ms) |
|---:|---:|---:|---:|
| 1 | 2.28 | 0.39 | 0.09 |
| 64 | 6.15 | 0.44 | 0.10 |
| 256 | 17.92 | 0.59 | 0.11 |
| 1024 | 69.96 | 1.51 | 0.17 |

The transformed ID contains the receiver once. Its range identifies the plain
branch. Escaping a name also uses one string builder. This removes exponential
ID growth, not all document copying. The musical seed still uses both children.

The current driver counts only logical expansion, `k × (n + 4) + 2` for
`outer(n,k)`. With 63 references, 256 values use 16,382 visits (accepted,
102.31 ms median); 257 use 16,445 (refused at offset 528, 1.74 ms). All 11
examples passed. With reachable-only construction, the played 256 × 63 case
still took 93.48 ms and Light Orbit with the tempo prefix took 8.87 ms.
The limit is provisional and cannot protect an audio callback.

## Browser feasibility is a separate check

The [browser fixture](../../web/live/tests/score-arena.spec.ts) shares compiled
Wasm-GC code and a fresh arena between a Worker and an AudioWorklet. It uses
two 1024-word slots, one live reader, a signed atomic grant and separate
request and result fields. Each run checks 120 publications, including 40
expiries, 24 abandoned half-writes and 15 delayed collections. The worklet
rechecks the live image every callback. The worker computes the expected
checksum independently and checks the returned grant, serial and result.

Chromium 159.0.8154.6 (virtual output), Firefox 159.0 and WebKit 27.2 on
headless Linux passed. The isolated editor played and fetched FLAC with
onsets off; removing COOP/COEP left editing available and reported the
playback requirement. The root Chromium harness loaded production Wasm and
rendered through its scheduler probe under isolation.

The logged publish-to-collection interval includes worker timer scheduling
and excludes deliberately delayed collections. It does not measure CPU time
in `process`. This probe uses patterned words, not a compiled score. It says
nothing yet about multiple retained readers, real adoption cost, worklet GC,
device underruns or Safari hardware. The production player still admits text.

## Phase 2: source identities and shared links

On the Phase 2 working tree, the release Node probe returned the same
acceptance and refusal reasons in all 60 rows before and after indexing
source identities. Median `playable_within` times (three trials, ms) were
9.97 → 10.89 for Orbit, 72.71 → 36.92 for outer114 and 70.04 → 40.84 for
wide. Both large inputs still fail the construction limit. These short runs
do not establish an improvement for ordinary scores.

`NEW_MOON_MOD=0 moon bench mini/score_writer_benchmark.mbt` measures writing
3,966 identical notes and 114 references, without the outer slow transform.
The initial links and origins alone took 189.28 ± 1.98 µs and 9,080 Int32
words. The expression writer replaces that layout. It took 4.32 ± 0.08 ms
and 37,079 words including the note values, sequence, frame, references and
ordered stack. It also computes musical seeds. Both runs reuse local storage
and start after resolution. Neither measures admission, publication or audio.
This stress input exceeds the logical work budget; its size does not prescribe
a minimum slot capacity for admitted programs.

## Phase 2: arrangement and bus settings

The arrangement case in the same benchmark writes a repeating song with 128
parts sharing a three-note section, each lasting 3/2 cycles. Writing the
settings, instructions, identities, spans and ID index took 38.52 ± 0.95 µs
after resolution. The benchmark reuses the destination array. It does not
measure admission, adoption or render time.

Writing each of the 11 shipped `.mini` files with `PlaybackInput::text`,
`resolve` and `write_layout` used 191–2,096 Int32 words. Light Orbit was
largest at 8,384 bytes. The mode and BPM matched `playable_within` for all
examples, as did song durations, occurrence and section IDs, and start/end
times for songs. These sizes exclude the material, routing and comparison
tables still to come. No audio was evaluated from the packed data.

## Phase 2: material clocks

With the root, count and four words per entry period, the 11 examples used
211–2,384 Int32 words. Light Orbit used 9,536 bytes. Reading the periods in
authored order, including repeats of shared sections, matched `PlaybackInput::lower`
for every example. The comparison covered clock sequences, not entry keys or audio.

The same 128-part layout benchmark took 39.48 ± 0.37 µs with the clock table.
The 3,966-note expression benchmark took 4.58 ± 0.23 ms with clock summaries;
it still stops before the layout work guard and material expansion. Both start
after resolution and use local storage. Neither measures the AudioWorklet.

## Phase 2: shared projections (option D)

With row offsets, branch choices and source frame spans, the 11 shipped examples
used 229–2,668 Int32 words. Light Orbit grew from 9,536 to 10,672 bytes.
Every row consumed exactly its choice range and the member periods matched
document playback in authored order. This does not establish event or audio
equivalence. Keys and routes are still missing.

`NEW_MOON_MOD=0 moon bench mini/score_writer_benchmark.mbt --target wasm-gc`
measured 24.89 ± 0.79 µs for the 128-part layout and 1.66 ± 0.15 ms for
the 3,966-note expression writer alone. Both exclude resolution and use local
storage. These separate runs do not isolate the cost of the representation.

## Phase 2: member addresses

The same 11 layouts including addresses, ordinals and sorted member indexes
used 273–3,407 Int32 words. Light Orbit used 13,628 bytes, 2,956 more than
the projection layout alone. Each section's index was strictly ordered by
key; dispatch periods still matched document playback. The address of
`s("bd")` grew by eight words per `.every(2,rev())` through eight wrappers:
four for the branch, three for `rev` and one back link to the receiver.
These sizes exclude musical comparison and routing.

## Phase 2: musical content groups

Including the local comparison index, the 11 example layouts used 361–5,036
Int32 words. Light Orbit used 20,144 bytes, 6,516 more than the layout with
addresses alone. This excludes signal routes and worker scratch.

`NEW_MOON_MOD=0 moon bench mini/score_writer_benchmark.mbt --target wasm-gc`
measured 3.98 ± 0.09 µs to merge two prebuilt indexes for 256 ordered operands
(128 references to a pair versus a flat overlay with an unrelated sibling).
The benchmark reuses both cursors. It excludes admission, member matching,
publication and rendering. The 128-part single-section layout took
28.81 ± 1.12 µs after resolution. These are fixture timings, not upper bounds.

## Phase 2: pair comparison

With precomputed Euclidean steps and sequence ranks the same 11 layouts
used 361–5,156 Int32 words. Light Orbit used 20,624 bytes (+480 bytes).
Each rhythm reserves its step count before computing the onset array. Each
step adds one comparison edge to an existing operand or rest, regardless of
operand size. The 128-step test checks exact fit and one word short.

The same Wasm-GC benchmark measured 11.06 ± 0.59 µs for a pair of 128-part
songs, each reusing one two-note overlay, with one note changed. This includes
joint ranks, arrangement comparison, placement offsets and all 256 match bits.
It reuses the cursors and excludes compilation, other slots, publication and
rendering. The member merge advances at least one side per comparison, at
most 511 comparisons across two 256-member images. This counts key comparisons,
not words: long addresses can be read repeatedly across placements.

## Phase 2: control routes

Adding routes brought the 11 layouts to 363–5,391 Int32 words. Light Orbit
used 21,564 bytes (+940 bytes). Shared Room Afterglow added the most route
storage: 383 words. These figures exclude compiler scratch and voice state.

Seven doublings of one `note("60").gain(saw)` produce 128 members. Their
route occupies 18 words: one root, seven two-way tables and one three-word
binding. The writer rejects 17 words and succeeds with 18 or 19. This counts
only the route, not the expression, projection or comparison data. Identical
references under different clocks require distinct paths.

## Phase 2: local bus reads

`NEW_MOON_MOD=0 moon bench mini/score_writer_benchmark.mbt --target wasm-gc`
measured 45.41 ± 1.73 µs per 120 Gain reads (10 batches of 2,172 runs).
The fixture combines weighted slots, Euclidean hits, reversal, fade and a
rate change. The reader and image are constructed outside the timed loop.

A separate local release Wasm-GC probe in Node paired 60,000 Gain and Pan
reads, adding an overlay, sine and `every(3,slow(2))`. After setup, without
warmup, none of the 2,034 instrumented construction sites in 606 functions
fired during the 120,000 reads. Both binaries summed to 33116.27312965555.
This probe is outside CI. It measures neither a full render quantum nor
the cold stack depth or timing of an AudioWorklet.

## Phase 2: local compiler and evaluator

Run `bash scripts/score_admission/check-examples.sh --target wasm-gc` from
the repository root. The script generates white-box tests from `examples/*.mini`
and removes them on exit. It compares every member in 13 windows per material
with the tracked document, including exact event times, order, sound, source
ancestry and discrete controls. Continuous controls allow for the document's
rounding of absolute time before it extracts a phase. All 11 sources fit at
44.1, 48, 96, 192 and 384 kHz. The table uses the wider 2/45-cycle calibration
window at 48 kHz. It reports compiler bounds, not the number of events heard.

| Resource | Highest example | Maximum | Local limit |
| --- | --- | ---: | ---: |
| Image, 32-bit words | Light Orbit | 5,391 | 16,384 |
| Comparison, words per image | Light Orbit | 2,603 | 32,768 |
| Calls and slot visits | Light Orbit | 237 | 3,500 |
| Row passes | Light Orbit | 292 | 3,500 |
| Scratch emissions | Kalimba Garden | 70 | 512 |
| Dispatched events | Light Orbit | 66 | 256 |
| Control visits | Shared Room Afterglow | 5,604 | 8,192 |
| Event recursion depth | Shared Room Afterglow | 18 | 64 |

The 64 KiB image allows about three times the largest example. Ranking keys
and comparison each have their own 32,768-word allowance, independent of
the 16,384-visit construction limits. Temporary instrument and slice rows
consume scratch even when they do not reach dispatch. Control visits count
scanning all keys for new events, including provider and clock traversal.
These limits do not include sustained voices or adoption across live slots.

`note("60").fast(5600)` followed by twelve `.fast(1)` wrappers reaches the
3,500 row-pass bound (250 possible events × 14 passes, including the frame).
The aligned window actually visits 3,486 rows. One more wrapper exceeds the
budget despite a small call count. This is an operation cap, not a deadline.

At 48 kHz and 120.001 BPM, after 7,686,163 blocks of 128 frames, the next
block of `note("60").fast(9.999997)` includes an onset at sample 33. Mapping
the block with a single signed numerator lost that onset. The [regression](../../mini/score_clock_wbtest.mbt)
uses the transport clock and checks both rows and the exact onset. A placement
at 1/999983 can instead require a reduced phase denominator of
89,998,470,000,000,000,000. The compiler rejects it before evaluation. The
grid test is sufficient, not necessary: it can reject a score whose individual
queries happen to cancel more factors.

A standalone JS BigInt oracle checked 100,000 forward and inverse maps in
release Wasm-GC. In 60,190 cases the mapped absolute numerator exceeded
signed Int64. Across the five rates, 20,000 windows and their 40,000 split
parts agreed with the oracle on all 495 onsets, including windows near clock
exhaustion. The oracle and the following instrumented probe are outside CI.

A local release Wasm-GC probe preallocated 512 rows and mixed endpoints.
It queried the first member of a sliced, reversed, instrumented pattern with
Euclidean hits, degradation, jux and every, then read Gain and Pan on its
outputs. Returning intermediate rational values had allocated in the first
prototype. With reusable fraction registers, 60,000 queries after setup hit
zero of 2,159 instrumented construction sites in 639 functions. Both builds
produced checksum 49519590.0207776. This standalone probe is outside CI.

For cold calls, each case used a fresh browser and 48 kHz AudioContext.
The page and worklet instantiated the same compiled module separately. The
constructor loaded local words before `process`. Page-side instance creation
took 1.0–1.3 ms in Chromium. Chromium tracing measured author script execution
in microseconds, one first callback and the median of the next 63, without
rehearsal. Neither figure includes worklet construction.

| Case | Event depth | First (µs) | Subsequent median (µs) |
| --- | ---: | ---: | ---: |
| Empty callback | 0 | 91 | 1 |
| One note with sine gain | 3 | 881 | 3 |
| 62 references | 64 | 642 | 5 |
| 31 mirrors | 64 | 690 | 15 |
| Mixed pattern | 20 | 933 | 19 |

Firefox and WebKit completed the two depth-64 cases and the mixed case with
the same depths and checksums as Chromium. No warmup was added. These samples
exercise the evaluator alone, without the real Player, shared memory handoff,
voice rendering or output copying. They do not establish a 2.67 ms deadline.

`NEW_MOON_MOD=0 moon bench mini/score_writer_benchmark.mbt --target wasm-gc`
measured 54.19 ± 4.81 µs to resolve, write and seal the small compiled-query
fixture (10 × 1,439 runs). Its cross-cycle query with retrigger, origins and
Gain took 5.27 µs ± 7.21 ns (10 × 16,176 runs). The input exists before timing
compilation; the query reuses the compiled image and evaluator. Neither
measurement is a Light Orbit restart or an end-to-end browser latency.

## Phase 3 boundary sweep prototype

Charging old and new members for their entire occurrence rejected 85 of
256 edits to [Shared Room Afterglow](../../examples/shared-room-afterglow.mini)
that the full sweep admitted. The other ten shipped examples had no decision
differences. This comparison assumed scheduled material switches. With
[immediate onset ownership](../../plans/002-browser-score-admission.md#seal-query-peaks-in-the-worker),
only the static query sweep remains.

The isolated probe appended `.gain(0.91)` to every literal `note`, `s` and
`chord` call. It compiled both versions with the Phase 2 compiler at 48 kHz,
128 frames and 1,000 BPM maximum (`W = 1/90` cycle). It sampled the midpoints
of 256 equal subdivisions of each song or 24 loop cycles, rounding down to
the fixture grid. At 2164/360 cycles in Shared Room Afterglow the read peaks
were 8,634 versus 7,098 against 8,192. Changing only existing gain values
admitted all 256 edits under both rules. These counts describe the fixtures,
not the frequency of rejection in live use.

Node 26.13.1, release Wasm-GC, warmed up. Each cell gives median / p95 in µs
per scan across 301 batches of 200 scans, alternating measurement order.

| Proposed transition | Whole occurrence | Full sweep |
| --- | ---: | ---: |
| Light Orbit, 4 switches | 0.80 / 0.90 | 1.02 / 1.15 |
| Shared Room Afterglow, 7 switches | 0.39 / 0.49 | 0.67 / 0.76 |
| 96 switches, 8 periods | 1.01 / 1.26 | 5.04 / 5.52 |
| Synthetic 256 switches in 256 groups | 8.51 / 9.14 | 21.56 / 25.34 |

Both kernels agreed with their respective interval-cell oracles across
19,137 cases and triggered zero instrumented Wasm GC constructions after
setup. The probe ran outside CI on preplanned states, presorted static edges
and integer fixture ticks. It excluded clock conversion, matching, Player
commit and DSP. Batch averages cannot establish a worklet deadline.

## 2026-12-13: packed kernel clock allocations

The [release Wasm-GC probe](../../scripts/score_admission/check-kernel.sh)
alternates two sealed Loops at a nonzero cut (48 kHz, 128 frames, 120 BPM).
Each iteration installs the comparison, queries a window, projects the whole
onset and release onto transport ticks, binds and transfers
a follower, reserves work for a 128-voice pool, samples half a cycle later
and retires the reader. Setup and pair comparison precede the counters.

| Clock reads | Constructions in 1,000 iterations | Gain and work checksum |
| --- | ---: | ---: |
| Reduced fractions | 4,000 | 4,375 |
| Direct ticks (production kernel) | 0 | 4,375 |

On Node 26.13.1 all four constructions per iteration came from `Rational`:
position at adoption, position and block span at query, position at follower
evaluation. The kernel now reads `Clock`'s tick, ticks per cycle and block
tick count as `Int64`. The probe requires zero constructions. It
does not exercise the Player, voice pool dispatch, DSP or worklet deadline.

## Phase 3 Player capacity

With the full MoonBit suite stopped, Node 26.13.1 ran the release browser
Wasm at 48 kHz and 128 frames. The [capacity probe](../../scripts/score_admission/measure.mjs)
uses one instance, enables observations, dispatches 128 simultaneous starts
across all standard pools, rejects an oversized edit, and verifies that the
old render advances to sample 256. Run `node --experimental-wasm-custom-descriptors scripts/score_admission/measure.mjs --capacity`
after the release Wasm-GC build. Times include wire transfer in each command.

| Operation | First trial (ms) | Median of 25 (ms) |
|---|---:|---:|
| Restart including compilation | 18.58 | 3.23 |
| First render | 6.62 | 1.75 |
| Restart and first render | 25.20 | 4.99 |
| Refusal and old render | 2.76 | 0.91 |

Four of 25 first renders alone exceeded 2.67 ms. These are Node timings,
not AudioWorklet deadlines. Moving admission cannot eliminate cold DSP cost.
Keep the startup warm-up and real worklet measurements as separate gates.

The 8,192-unit control budget now covers onset reads plus per-pool follower
reservations. It limits operations, not time. In the [Player test](../../player/session_model_wbtest.mbt)
a candidate with 8,120 onset reads fits on restart but fails while old voices
need more than 72 units. The rejected render matches unedited stereo samples.
The kernel probe also audits generated native C (74 reachable functions).
The full Player still constructs Wasm-GC objects: over 1,000 active signal
blocks, enabling observations added zero to the 116,214 constructions.
