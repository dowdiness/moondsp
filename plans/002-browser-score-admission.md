# Plan 002: Move browser score admission off the audio thread

**Replaced (2026-12-30).** The engine of the browser is no longer in the audio callback, so the
arena, its models and its checks are gone. See
[ADR-0059](../docs/decisions/0059-the-engine-renders-ahead-in-a-worker.md). What follows is kept as a record.
Its links to the arena lead to files of `6bd87bbf`.

**Status: DONE.** The [single-grant arena](../specs/score-arena/README.md)
is the accepted design for [#570](https://github.com/dowdiness/moondsp/issues/570).
Phase 1 passed the [baseline and browser checks](../docs/performance/2026-12-12-browser-score-admission.md).
Phases 2–5 implement the [browser cutover](#5-switch-all-browser-consumers-in-one-release)
with [one Player selection (D3)](#commit-one-player-selection-d3). The worklet
receives sealed scores only. [Phase 6](#6-demonstrate-the-complete-path-before-release)
adopts option D: keep structural resource limits deterministic and qualify
real-time performance separately. [Phase 6D](#6d-change-only-what-a-failing-case-justifies)
is complete with D2 for voice-bound signals. [Sustained edits (6E)](../docs/performance/2026-12-15-playback-pressure.md)
are complete. [Phase 6F](#6f-qualify-each-measured-profile) separates the
implementation contract from qualification of a specific playback profile.

**Completion decision (2026-12-16).** The only browser score path compiles
off the audio thread. The worklet decides without waiting or allocating.
The original six finite Quint models passed, including 69 expected counterexamples.
The shared arena and kernel checks observed zero Wasm-GC constructions.
The shipped examples passed on Wasm-GC, JS and native. Browser recovery
and musical behavior passed across Chromium, Firefox and WebKit after
rerunning failures separately. The mobile restore test now allows time for
all three observation windows without changing any individual deadline.

Device qualification is separate:
both virtual profiles missed steady headroom, and neither establishes
physical output continuity. Keep those results and the response targets.
Do not change admission, add a fallback or retune the editor to pass a run.

## Seal the publication boundary (P1–P5)

- P1: copy the complete local Program into the granted slot in one transfer.
  Keep the array and the comparison rows private. No JS write callbacks.
- P2: return one submission closure from the authoring module. Only it owns
  `Available(base?) | Published(base?, next, id)`. Acquire the previous
  decision on demand. Refusal preserves the base. No separate JS settlement.
- P3: the graph owns `Idle | Working(next?)`. Stop drops the unsent edit;
  the in-flight worker still reports completion before the next submission.
- P4: export the numbered Publication directly. Share header offsets between
  the writer and reader and test the actual linked ABI against the JS reader.
- P5: keep Phase and the preallocated shared selection. Share the rule for
  continuing a performance, not the local and shared installation machinery.

The seventh model, [publisher ownership](../specs/score-arena/publisher.qnt),
checked 6,827 distinct states with up to four submissions and two independent
sample layout commits. Safety and eventual completion under weak fairness
passed. All six injected faults failed as expected. Both a delayed acknowledgement
after Stop and a layout wait during ongoing playback were reachable.

The worklet publishes the committed local sample count. The compiler waits
for that prefix before using a grant. The running score keeps rendering.
Gates own their deadlines even after the song detaches. The controller reuses
three notification records, leaving synchronous copying to MessagePort.

Keep the warmup image generator on the authoring side. Check its output
byte for byte and preserve decisions, PCM and the existing allocation ceilings
in the arena and replay tests.

## Implementation overview

The Player uses [route-local age (I)](#separate-position-from-age-i)
and [immediate onset ownership (E+F)](#one-score-owns-future-onsets-ef)
around one current score. The [finite Quint checks](#prove-the-smaller-protocol-before-wiring-it)
passed for the single base and two-row carry model.
The indexed expression DAG, integer draws and [compact branch IDs](../docs/performance/2026-12-12-browser-score-admission.md#shared-branch-ids-stop-amplifying-names)
are in place. `ResolvedScore` carries pattern and song roots before any document
construction. Resolution checks all declarations, including instrument receivers.
Only reachable expressions build documents. The 16,384-visit allowance covers logical expansion
of used material only. It is not an image capacity or a time guarantee.
`TrackedScore` pairs the resolved roots with exact source identities before
document construction. The private [writer](../mini/score_writer.mbt) emits
[Mini expressions](../mini/score_instructions.mbt) into caller-sized local storage.
Each instruction separates ordered child offsets, musical values and origins.
The [tests](../mini/score_writer_wbtest.mbt) cover capacity, backward links,
all 26 tags and musical seed parity with documents. Only the [compiler](../mini/score_compile.mbt)
can seal the written prefix. Dropping a job between stages or occurrences
discards the partial image without publishing a score or reporting an error.
The [layout writer](../mini/score_layout.mbt) stores BPM, delay and master
settings, expression roots, section rates, occurrence spans and song ending.
Parts share section data even when a fill changes their duration. Authored
order controls dispatch; an ID-sorted index supports arrangement comparison.
The [layout tests](../mini/score_layout_wbtest.mbt) check both orders, exact
timing, bounded storage and slot reuse.
The [projection compiler](../mini/score_projection.mbt) implements option D.
Each node summarizes its whole period, member shape and projection height
bottom up. A uniform subtree shares a clock. Mixed subtrees apply pending
time transforms inside out. Before projection, count every placed member
(limit 256), including repeated sections, and cap selected path height at
64 including section placement. This bounds extra period transformations by
256 × 64 without a separate work counter. The query analysis independently
counts recursive frames inside opaque operations.

Store each section once. Adjacent offsets delimit each member's clock and
ordered stack or chord choices in the shared DAG. Loops require a period;
song rows distinguish one-shot from repeating material. Frame origins use
the whole literal's numerator before projection or outer transforms, with no
wrap if the period is unrepresentable. The [projection tests](../mini/score_projection_wbtest.mbt)
compare clocks with document playback and check raw choices and both limits.

The [member key](../mini/score_address.mbt) pairs an address with an ordinal.
The outermost reference owns all its projected members in order, independent
of its definition. Otherwise the address belongs to the selected atom, chord
or opaque operation. Address records stop at references and use local traversal
numbers for shared callback receivers. Store a chord or reference address once,
sort the runs by key and keep dispatch in authored order. For Mini songs the
occurrence ID scopes this index; the only layer is `main`. The [edit tests](../mini/score_address_wbtest.mbt)
compare key equality with document entries, separately from musical equality.

The [content compiler](../mini/score_music.mbt) assigns each projected member
a local group. The [rank merge](../mini/score_rank.mbt) reads two immutable
indexes into scratch. Only joint ranks are comparable across images. Shared
overlay edges stay shared in storage; the compiler checks the sum of logical
overlay widths before scanning them. The [differential tests](../mini/score_rank_wbtest.mbt)
cover ordering, duplicates, transform boundaries and unrelated groups.

Euclidean rhythms use `EuclidRhythm::onsets()` just like `Pat::euclid`.
Reserve one word per step before computing onsets. The comparison sequence
shares its operand and rest; authored parameters still determine the address
and musical seed. The [pair comparison](../internal/score_program/internal/core/match.mbt) merges the
sorted occurrence and member indexes. Phase 3 needs only the [predecessor of
each continuing loop](#compare-only-the-current-score), not Song member matches.

The [route compiler](../mini/score_routes.mbt) stores a route root after the
sorted member index. Follow raw stack, every and jux choices until the route
applies to the entire subtree. Each provider links to its enclosing providers
and the event time maps at its merge. The same reference in the same context
shares a route. The [route tests](../mini/score_routes_wbtest.mbt) compare the
[control reader](../internal/score_program/internal/core/control_reader.mbt) with live document readers.
Both readers reflect position while keeping age forward under I.

One reader reuses two [mixed time registers](../internal/score_program/internal/core/score_time.mbt) per playback
thread. It takes a selected route, scans all bindings and follows at most 64
clock edges per matching binding, including inside opaque members. A shared
clock costs a traversal each time. Slot selection uses binary search; an
overlay may visit every child before finding a value. The [bus tests](../mini/score_bus_wbtest.mbt)
cover exact boundaries, left limits and signed cycles. Periodic signals use
the phase alone. Square waves compare integer phases before conversion.

Option C uses a signed floor cycle and a reduced nonnegative phase. The
[clock analysis](../mini/score_clock.mbt) starts from 240,000 ticks per Hz
per cycle, independent of tempo. For each placed member it combines the tick,
occurrence, repeat and period denominators before applying the section rate.
For a map n/d and input grid D, H = D/gcd(D,n). Require H × (n+d) to fit
Int64 before propagating H × d. The inverse cancels d. Reflection needs no
larger grid. Whole onsets and point samples are bounded separately by the
product of path factors (at most 10,000,000 per path). Only whole onsets
need a signed numerator for integer draws and source positions. Reject an
unprovable path before sealing; arithmetic failure is never a rest or an
absent control. The [clock tests](../mini/score_clock_wbtest.mbt) cover real
transport ticks, partition boundaries, inverse maps and precision limits.

The [cost analysis](../mini/score_cost.mbt) bounds each placement over the
scheduler's maximum window. The compiler combines overlapping placements
including repeat seams, with independent peaks for visits, row passes, scratch rows,
events and control reads. The [evaluator](../internal/score_program/internal/core/score_query.mbt) borrows
one sealed image and reuses rows and time registers. The [differential tests](../mini/score_query_wbtest.mbt)
compare ordered events, origins and controls against authoring queries.
See the [local profile and cold measurements](../docs/performance/2026-12-12-browser-score-admission.md#phase-2-local-compiler-and-evaluator).

**Rotation and subdivision (D + P2).** Compile `iter` and `ply` as six-word
unary instructions, erasing counts of one. Keep the child shared. Rotation
maps each parent cycle `c` to child time `t + (c mod n)/n`, using Euclidean
remainder for queries and controls. Use that same offset to map events back.
A rotated piece can straddle two child cycles. Preserve the boundary side
and age; combine each member's period with `n` by LCM. Subdivision preserves
the clock and period.

Split whole events before intersecting with the visible window. Fill the
existing row array backwards, then close the gap at the front. Input `i`
can write no earlier than `i*n` relative to the first row. Copy only the
live reference path; keep the source frame, voice, slice and route. Reserve
`n-1` extra rows per child event, up to `n` times the events and reads, and
three passes per candidate. Never repeat the child query. Charge `n` to
whole-boundary growth without scaling the tick grid. Check split windows,
point lookups, update identity, swept costs, shared playback and allocation
limits without changing the arena or browser ABI.

The [local compiler (C4)](#compile-for-one-scheduler-c4) binds a cue to its
player. `Cue::start()` returns that player. An opaque `Playable` keeps the
music and tempo together. The run owns its cursor; the compiler proves clock
closure without storing per-occurrence proofs in the image. Local replacement
compares against the current score. The [compiler worker](../web/live/src/compiler-worker.ts)
compares against the last accepted score before publication. The shared
[reader](../web/score-arena.js) uses the same evaluator through a linked
[Wasm load](../web/score-reader.wat) in the [production worklet](../web/scheduler-processor.js).
The [Player properties](../player/session_model_wbtest.mbt) cover exact cuts,
carry, release, steal, replay and rejection against an unedited render.
The [capacity probe](../docs/performance/2026-12-12-browser-score-admission.md#phase-3-player-capacity)
still crosses the browser quantum, including some first renders alone.
Local per-image bounds do not establish a deadline for adoption or DSP.
Keep the steps in order. Do not release a partial migration or a selectable
second path. Mark the index DONE only after the final checks pass.

## Check the starting point

Baseline: `origin/main` at `9ad4cfb986dd33710e7387a447784b53f31a7b8c`,
2026-12-12. The original measurements and prototype predate this revision.
Start implementation on a branch containing this baseline and the model.

```bash
git diff --stat 9ad4cfb986dd33710e7387a447784b53f31a7b8c..HEAD -- \
  browser browser_authoring internal/score_program mini pattern player scheduler voice transport \
  web scripts specs/score-arena docs/browser-api-contract.md .github/workflows
bash specs/score-arena/check.sh
```

Compare changes with the contracts below. Use `NEW_MOON_MOD=0 moon ide outline`
and references for MoonBit discovery. Read [the playback terms](../CONTEXT.md),
[Mini semantics](../docs/mini-notation.md), [the browser contract](../docs/browser-api-contract.md)
and ADRs 0025, 0029–0033, 0037, 0039 and 0040. Stop if a newer contract
conflicts with a decision here. Do not overwrite unrelated voice or graph changes.

At baseline, `audio.ts` sent the draft through `web/scheduler-processor.js`
and `web/playback-controller.js`. `browser/internal/playback_host/live_update.mbt`
decoded it and ran `playable_within`, `Score::from_mini`, `Player::cue` and
`replace` or `start` on the audio thread. Moving just the parser would have
left player-bound construction there. A `Cue` holds its own Player;
never transfer a handle, closure, Wasm instance or GC heap between realms.

## 1. Capture the contracts and test the browser boundary first

- Reproduce the issue on this baseline in a release build. Save a dated record
  under `docs/performance/` with the exact source generators, formats, browser,
  toolchain and measurements. Include [Light Orbit](../examples/light-orbit.mini),
  the 343,200-instance case, the 3,966-value sequence with 114 and 115 references,
  and the doubling DAG at depths 6 and 7. Keep the original inputs unchanged
  even if the new construction budget rejects one. Separate construction,
  delivery, adoption and steady render. Never run a multi-second baseline on
  the audio thread of an interactive session.
- Capture ordered events, exact whole/part times, material clocks, origins,
  signal samples, effective tempo, pending counts and refusals from the current
  executor. Extend the existing Mini, scheduler and Player session tests. Use
  these as migration oracles, not as a second runtime. Record the intentional
  integer `degrade`, route-local ramp and immediate ownership changes separately.
- Exercise a fresh session arena with actual Worker and AudioWorklet in the
  `web/live` browser matrix **before** building the full compiler. Pre-create
  fixed views, one signed Int32 control word, distinct request/result regions
  and fixed image slots. Test the actual Wasm-GC imports for indexed reads and
  worker writes. Share compiled code via `wasm-module.ts`, not instance state.
  The earlier shared spike used a MessagePort ACK; it did not test this protocol.
- Run positive and negative isolation tests. Vite and `web/live/public/_headers`
  already set COOP/COEP. Check the served documents, workers, Wasm and samples,
  including the root harness. Without isolation, keep editing available and
  report that live playback cannot start. `?onsets=0` disables observations only.

**Exit:** alternating patterned payloads and result checksums survive repeated
slot reuse, delayed collection and cancellation in real browsers. Stop on torn
reads, unsupported required deployment targets or a need to wait in the worklet.
Do not add a transfer fallback.

## 2. Compile Mini once into a bounded, platform-free program

- In `mini/` and `pattern/`, resolve syntax and source identities once into
  `ResolvedScore`. Feed its indexed expressions directly to `ScoreWriter`.
  Authoring documents must not be a serialization step for playback. Share definitions
  across distinct reference origins. Define the closed instruction set from actual
  Mini constructs, including arrangement, transforms, buses and signals. Keep
  arbitrary `Pat::from_query` and non-Mini authoring out of the browser image.
  Keep compiled DSP and the public `Patch` API unchanged.
- Use a typed indexed DAG and depth-bounded structural recursion, not a VM
  with hand-written continuations. Derive simultaneous call depth from the
  actual kernel calls, including nested provider and signal queries, without
  assuming tail calls. Start with a limit of 64. Preallocate only data the
  calls must share (origins, merge scratch, outputs). Check measured depth
  against the derived bound and stress the deepest allowed paths on cold
  AudioWorklets. A synthetic recursion probe is not a bound on real frames.
- Bind a session profile to the actual format and maximum query window.
  `compile_score` writes through a private bounded writer and returns a
  `CompiledScore` only after sealing the complete program. The Player can
  still refuse a replacement with `RestartRequired`.
  Resolve offsets, lengths, index domains and all reachable words
  while writing, including on reuse after a longer score. Do not serialize a
  closure graph, reparse bytes on the worklet or expose an untrusted image API.
  Keep shared memory and Wasm import wiring in the browser adapter. Use the same
  program semantics with local storage in tests and audition.
- Separate three constraints. Never convert them into a weighted sum:
  1. **Capacity.** The private worker writer reserves each actual range before
     writing instructions, edges, constants, origins, musical timing or the
     comparison index. Check against remaining space before arithmetic. Count
     shared storage once. Only sealing creates a `CompiledScore`; failure leaves
     the grant with the writer and returns a located `SourceProblem`.
  2. **Work.** Length and nesting bound syntax. Never materialize expanded
     identity strings. Memoize context-independent results. Bound work that
     can grow independently of storage: context-specific origin visits, virtual
     overlay scans, sorting and cross-slot comparisons. Saturate summaries before
     traversal, including the work of computing the summaries themselves.
     Calibrate separate limits from measured images and operations, not timing.
  3. **Cancellation.** Yield between bounded batches. Discard superseded work
     before publication without a source error. Batch size, elapsed time and
     edit history cannot affect admission. Only the Player decides `RestartRequired`.
- Exercise exact fit and one beyond each limit, monotonicity, shared vs repeated
  inputs, cancellation and shorter rewrites of dirty slots. Compare independent
  operation counts with the bounds. QuickCheck identical outcomes and sealed
  contents across batch sizes, histories and schedules.
- Keep source ancestry, material keys and clocks separate from musical content.
  Read raw overlays as ordered concatenation. Drop empty operands and collapse
  singletons only in the content view. Keep duplicates and stop at transforms.
  Compute logical length and content height bottom up, independent of physical
  depth. Bound the sum of logical visits before traversal, including repeated
  scans during sorting. Do not expand shared subgraphs into the image.
- Order content groups at compile time by normalized height, operation,
  canonical values, logical arity and ordered child ranks. Merge two ordered
  indexes bottom up in the worker, assigning joint ranks in reusable scratch.
  Read overlay operands into temporary rank buffers. Compare contiguous value
  ranges lexicographically, never offsets, padding or source identities.
  Bound comparison for a single pair of admitted images up front. Emit musical
  ranks and matching indexes only where required for Loop continuation.
  Source admission must not depend on edit history or cache hits.
- Keep query cost rules beside their operations. Count execution visits, events,
  signal reads and dispatch separately from construction. Keep positive-denominator
  reduced rational time and half-open windows through scheduling. Preserve authored
  traversal order independently of the sorted material lookup index.
- Replace the Mini discrete `degrade` draw everywhere it is used. Start with
  zero. For each of musical seed, local reduced onset numerator and denominator,
  XOR its signed two's-complement word into the accumulator, add
  `0x9e3779b97f4a7c15`, then apply the SplitMix64 finalizer with wrapping 64-bit
  arithmetic and logical shifts. Drop when the high 53 bits are below the
  compiler's `ceil(p * 2^53)` threshold. Use whole begin, otherwise part begin.
  Keep seed order within a literal. Delete the old draw; do not change unrelated
  DSP randomness or continuous signals.
- Keep warmup out of `CompiledScore`, the arena protocol and musical validity.
  First measure the release evaluator without warmup. Separate runtime
  construction, empty callbacks, first sounding block and steady rendering.
  If first use still misses the deadline, compare one-time exercises of the
  actual kernels in a worker sharing the module and in the target worklet
  before readiness. Do not add per-edit rehearsal, a warmup flag in render,
  or a cache of supposedly compiled operations. A worker sharing code is an
  optimization, never a guarantee about the engine's compilation state.

**Exit:** differential tests cover every shipped example and each operation.
QuickCheck checks partitioned windows, negative and large times, 120 subdivisions
at 3× speed, aliases, sharing vs duplication, overlay regrouping, order,
multiplicity, empty operands and limits just below/at/above capacity. Check
joint ranks against a small expanded-tree oracle with unrelated extra nodes.
Compare native, JS and wasm-gc draws with independent integer vectors, including
threshold neighbors, endpoints and monotonicity. Measure real image sizes and
work counters. Stop if any valid Mini construct requires a source fallback, or
if a shipped example cannot fit the calibrated profile. The synthetic 1 MiB
payload and eight slots are not product limits.

## 3. Make adoption a bounded transaction on the real Player

### One score owns future onsets (E+F)

At the next unrendered sample, let `d` be its exact musical position on the
worklet, not the time of submission or completion in the worker. A successful
continuing Replace changes the score used for **all** subsequent queries.
The old score owns starts strictly before `d`; the candidate owns starts at
or after `d` until the next decision. Intersect this rule with each half-open
block and occurrence. Use the actual whole onset, not a clipped fragment or
the rounded sample of delivery. In particular:

- An old note crossing `d` keeps its controls, release and deadline basis.
  A tempo change retimes musical deadlines only. A new
  note that started before `d` does not retrigger. A new rest stays a rest.
  Preserve old carry even when dispatched at the same sample as a fresh start;
  dispatch carry first. Never deduplicate distinct events by sample or key.
- Add, change and remove use the same cut. No exit wait, future material
  reservation, onset search, voice kill or catch-up. Acceptance does not
  promise an audible attack. An edit can interrupt a phrase or put two
  attacks close together. This is a deliberate change to live performance.
- Loop position is measured from run start. Song position is measured from
  the authored start of the specific occurrence in its specific repetition,
  at section rate. No reset origin or tick rounding. Keep the arrangement
  rule of ADR-0033. Inside a compatible occurrence already underway, even a
  newly added member contributes its future starts. A nonrepeating member
  with no remaining starts contributes none. No skipped-material state.
- The score at the cut supplies dispatch order, identities, variation and
  musical clocks, even for continuing members. Undo restores future periodic
  events, not past sound, random DSP state or elapsed fades. Treat each
  accepted edit as real: A → B → A can reset age even at one paused position;
  an unpublished B cannot. A rejected or expired B changes nothing.

This supersedes the current reservation and late-join contracts for the
planned cutover. Replace the rules in the local and browser paths together.
Keep the period only for operations that actually need it. Do not reject a
long finite pattern just because an edit boundary cannot be constructed.
Audit each use of period in projection, equality and grid proofs before
removing any independent construction or numerical bound.

### Separate position from age (I)

Position selects events, periodic providers, slots and `every` branches,
including the side of a reflected boundary. Age measures time since entry
for Loop and since section start for Song. A positively scaled path scales
both coordinates; `rev` reflects position and flips its side, leaving age
alone. Use one map definition. A Ramp observes age, regardless of range;
`fadeIn` and `fadeOut` remain ordinary gain compositions. No `ignoreRev` flag.
Select the route by position, then use its product of positive local rates,
including the signal rate exactly once. No integration, per-branch timer or
restart on a rest, first read or first note. A fixed path advances monotonically;
switching speeds inside `every` can jump backwards. Put a fade outside the
branch for a uniform fade. Do not add new slot-level binding syntax.

Keep entry ticks in two preallocated Loop tables indexed by dispatch order.
Start from zero on a new run. Preserve the tick of a matching unchanged
member, otherwise use the decision tick. Changing its notes restarts its
fade even if the ramp expression did not change. A tempo-only edit does not.
Song needs no entry table. Bind each follower to its original clock by value,
including its repetition, not a pointer into either reusable table.

Prove the domain by construction. Accept Loop entry only from that session's
transport tick, never an arbitrary `Rational` passing `contains`. Use the
same local position for both Song coordinates before route transforms.
Subtract Loop phases before scaling, using floor and borrow. With ticks per
cycle `T ≤ 92,160,000,000` and whole-onset denominator `q ≤ 10,000,000`,
`lcm(T,q) ≤ 921,600,000,000,000,000`; two ticks need at most `T`. Prove
each call site supplies a tick or whole onset, not an arbitrary clipped time.
Keep age `c+p/q` and rate `n/d` factored. For `c ≥ d` a ramp is complete;
otherwise `c*n < 10^14`. Compare `p*n` with `q*(d-c*n)` by the existing
split product when `0 < d-c*n < n`. Convert only the interior signal value
to Double. Never build the scaled denominator. At 384 kHz the onset `1/101`
after entry tick 912475247 slowed by 9999991 gives the reduced fraction
`53/93081516226560000000`, beyond UInt64. Keep this regression.

This argument covers the evaluator, not the whole scheduler. Prove separately
that repeat selection, section placement, inverse onset projection, deadline
retiming and reads through release fit through the transport horizon. Compare
factored positions exactly and round only at sample dispatch. Exhaustion is
not a rest, a reset to cycle zero or a missing control.

### Separate program construction from playback (D2)

Move the Phase 2 program implementation out of `mini` before wiring it into
the scheduler. Under `internal/score_program/`, expose two facades that use
`pub using` to re-export selected types and free functions from one core.
Both use the same opaque `Program` type. Do not wrap, copy or convert a
program at this boundary. Remove the moved implementation from `mini`.

| Package | Responsibility |
|---|---|
| `internal/core` | Own the instruction set, bounded writer, layout, projection, ranks, exact comparison, clocks, cost proofs and evaluators. Keep each cost rule beside the operation it bounds. |
| `build` | Expose typed construction, analysis, sealing and full pair comparison to the compiler and worker. Only successful sealing produces a new program. |
| `read` | Expose bounded access to sealed settings, placed materials, certificates, queries, follower evaluation and request match results. Never expose a builder, full comparison, raw words or a constructor from slot numbers. |

Keep syntax, name resolution, source tracking, lowering and mapping failures
to `SourceProblem` in `mini`. The scheduler owns entry clocks, continuation,
carry and voice bindings. The Player owns session decisions. Only the browser
adapter knows shared memory, Wasm imports and the grant protocol. Local and
shared storage must use the same program semantics.

Bind a `Material` to its source program and placement. An operation on that
material must not take a second program that could disagree with it. A
`Follower` can evaluate signals and contribute to the live census without
returning a program, material or slot. Use preallocated rows for mutable
state; do not reconstruct per-member objects on adoption.

Enforce the split in [the import checks](../scripts/check-architecture-boundaries.sh).
Only the two facades import the nested core. Keep the core independent of
`mini`, scheduler, player, voice and browser. Allow `build` only on the
construction side, never in scheduler, Player or worklet packages. MoonBit
blocks direct access to the nested core but permits importing either facade.
Keep score program types out of the generic voice pool and public APIs.

### Compare only the current score

Only the latest accepted score supplies future events. No voice or carry can
become that score. The grant names one immutable comparison base or none;
it cannot change until this transaction is decided. Play, Pause and natural
end can change the decision context, never the base. The worker computes a
fact about the pair, not the decision or an entry tick.

- Restart or no base: no comparison. A change between Loop and Song is a
  different arrangement. For Song → Song compare only sorted occurrence IDs,
  spans (including silence), repeat mode and repeat length. Rates and content
  may change. There is no per-member age to inherit. Remove section-pair
  caching, Song joint ranks and the multi-image C4 relation.
- For Loop → Loop merge member keys with ordinals and exact joint musical
  ranks once. Publish `Fresh | Continue(oldIndex)` in candidate dispatch
  order. Continue only for equal keys, musical content and clocks. Missing
  and changed predecessors have the same effect. An equality bit cannot
  recover the old tick after reordering. Never install an old program for
  an unchanged row.
- Reserve one 256 × UInt16 row (512 bytes) plus a request discriminant.
  Zero means Fresh; 1…256 identify predecessor 0…255. Write every used cell,
  read only the typed Loop variant and only its candidate count. Bind the
  result to this sealed pair inside `read`. The two Loop tick tables require
  4 KiB total at 256 × Int64 each.

### Plan the transition before mutating playback

- Separate static cue preparation in `player/score.mbt`, `player/player.mbt`
  and `scheduler/internal/playback/` from decisions that require current state.
  Preallocate entry tables, indexes, query/event buffers, transition scratch,
  reader storage and result rows at setup. Read the sealed program by index.
  No new Player, reconstructed snapshot, whole-image scan or graph compilation
  at adoption. Keep one scheduler continuation rule for browser and local use.
- Preflight against the **latest accepted** arrangement and actual transport.
  For Playing/Paused Replace, consume the worker's arrangement result. A
  different arrangement requires `RestartRequired`. For a
  continuing edit use the actual tick (frozen while paused). Plan all tempo
  changes and musical deadlines without touching physical deadlines. Check
  end, repeat, window and the combined work budget before committing anything.
- Empty/Ready install a ready score at zero. Ended Replace checks future Play
  from zero and preserves voices and the final carry batch on their old clock.
  Budget that work independently of future zero-start playback. Preserve Fault rules. Explicit
  Restart preflights from zero, clears voices, carry and effects only on success
  and starts. Include reset work in the deadline. Play after Ended starts fresh.
- Fill the inactive tick table in one candidate-order pass, copying from the
  active table only for Continue during playing/paused replacement. Commit the
  program, table, tempo, deadlines, effects settings and work reservation as
  one infallible step before querying. Rejection and expiry leave the active
  state and its budget unchanged. No sorting, reconciliation list, lookup by
  key, speculative voice steal or old-score query on the worklet.
- Census roots after the decision into fixed scratch. Transfer before dropping
  roots. Never recover a reference from a recycled slot number. The current
  score is stable and the live set can only shrink between decisions. Grant
  selection scans a bounded table; no shared counters or release messages.

### Bound each image and count distinct live slots

Use one **96 KiB (98,304 byte) slot** per image. The bounded writer reserves
actual ranges, including header, alignment, program, indexes, placement times,
query peaks and follower costs. Keep clock proofs and sweep scratch worker-local. Share space
without fixed partitions. If a range cannot fit, return a located `SourceProblem`
without sealing or publishing. The Phase 2 program limit of 16,384 words is
not a separate physical partition. Keep that bound until construction work,
comparison work and scratch sizes are proved independently of it.

For `V` total voices, live roots are one accepted score, at most `V` voice
bindings and at most one image behind **all** carry rows. One advancing block
queries only one score and drains the previous batch before producing another.
Paused decisions generate no events. A static row owns its values. Release,
observation, effect tails and diagnostics must not introduce extra roots.

Allocate `V+3` slots. At `V=128` this gives 130 live images at most (12.1875
MiB) and 131 physical slots (12.28125 MiB) including one grant. No live-byte
counter or slot-capacity refusal. Refuse work or size violations separately.
With two voices, play A, then B, then C, each producing a carry delivered
before the next batch. After adopting D, voices can hold A and B, carry C
and current D. Four slots leave no grant. Five suffice. Prove the one-batch
premise including finite endings before relying on this sizing. If false,
stop and revisit ownership; do not truncate carry or wait for a release.

### Seal query peaks in the worker

Only the candidate can generate fresh starts in an adoption block. Keep the
static occurrence analysis, including repeat seams and multiplicity for the
maximum supported window. A window starting at `t` with width `W` touches
`[a,b)` iff `a-W < t < b`. Close before opening at ties. Compare with an
independent interval oracle including multiple wraps, nonuniform sections,
width ± one tick and Shared Room Afterglow. Keep separate upper bounds for
calls, passes, rows, events, depth and reads. No cross-image sweep, dynamic
edge sort or combined old/new query charge. Old carry has already been queried.

Budget adoption and the following render together: bounded decision work,
clock/deadline changes, occurrence traversal, fresh query and onset controls,
carry and fresh dispatch, followers, DSP, sample ingestion, effects, observations
and publication. Reserve at the maximum permitted tempo and calibrate real
operation costs including age arithmetic. Measure rejection plus old render
and restart plus first render too. No submission-frequency averaging.

### Retain only the signals a voice still reads

Adopt option D for [follower ownership](../specs/score-arena/followers.qnt).
Copy onset values and required identities out of query scratch. A static
voice owns no score reference. For a nonempty set of time-varying keys the
patch actually follows, retain one binding per voice generation: the live
image, route, original material clock and keys. Keep score details out of the
generic voice pool. The pool determines liveness. Gate-off preserves the
binding through release; idle, kill and steal retire it. Use the same read
for DSP and observation, even when an unchanged value needs no DSP write.
Observation rows own their data and never pin an image.

Use one onset representation for direct dispatch and carry. A fractional
onset rounded to the next block keeps its original values, musical span and
optional binding. Resolve tempo-dependent units and deadlines at dispatch.
Pause and Replace preserve carry. Consume it once before fresh onsets on the
next advancing block, transferring any binding before dropping its root.
Include outstanding carry at finite end; clear it on restart, reset or fault.
One buffer of `E` rows suffices for a query limit of `E` events, but bound
dispatch separately for up to `2E` attempts from adjacent blocks.

For each pool with `V` voices, seal `M` in the worker as the maximum cost of
one follower from that pool in the candidate, zero if none. This whole-score
bound may include past sections. Do not include old carry. Start with `V × M`. For
each sounding voice (release included) and each carried onset routed to that
pool, take the positive excess of its follower cost over `M`. Add the largest
`V` excesses, keeping duplicates, then sum the pool bounds. Each such excess
can occupy at most one voice. Count distinct images only for arena capacity.
Use fixed scratch, prove arithmetic bounds and reject before mutation. Do
not predict envelope completion or freeze old signals to fit a new score.

At **Ended**, the old score generates no new onsets. Use `M = 0` in each
old pool, keeping the largest `V` costs across voices and carry with duplicates.
Sum those pool bounds. Separately compute fresh playback from zero: candidate
onset work plus the sum of `V × M` across its pools. Reserve the **maximum of
the two totals**. Play clears old readers before starting, so the two loads
cannot overlap. The last active reservation already covers the old residual;
preserve that guarantee across repeated selections without rescanning old music.

Check arbitrary pool sizes and multiple carries with QuickCheck against a
small exhaustive dispatch oracle. Cover shared routes, paused edits, stale
handles, carry across tempo changes and a steal into a static voice. Measure
the integrated cost at full slot capacity before fixing the work limit.

### Prove the smaller protocol before wiring it

The [Quint checks](../specs/score-arena/README.md) cover three finite models.
TLC explored 30,544 protocol states (2–4 slots), including cancellation,
expiry, worker loss, same-slot reuse and conditional progress. The comparison
base stays current after every decision. The separate two-voice model explored
88,734 states with five slots and up to two carry rows. The pool reservation
matched the independent dispatch oracle. Four slots stranded the next grant;
five always left one available, including at four live images while paused.

Keep the [negative checks and witnesses](../specs/score-arena/check.sh) with
the models. They include two old rows moving into distinct voices after
Ended and an intervening edit. The [selection model](../specs/score-arena/selection.qnt)
checks preflight and commit against an abstract base and retained reader.
These finite checks do not establish composition or cover
arbitrary voice counts. Test the implementation's complete reader census,
batch drain order and comparison contents independently below.

### Phase 3 exit criteria

Check generated `.mbti` files and compile a positive fixture that passes a
sealed program from `build` to `read`. Require compile failures for direct
core imports from scheduler, construction or full comparison through `read`,
forged programs and extracting a material from a follower. Test that the
import check rejects a scheduler dependency on `build`. Run the Phase 2
differential properties across the split. Audit generated native calls and
instrument release Wasm-GC for binding, carry transfer, reuse and evaluation.

QuickCheck Loop predecessors against independent key and content search. Cover
all 257 encodings, injectivity, reordering, duplicates and dirty scratch. Check
Song arrangement without musical ranks, including silent parts and rate edits.
Compare integer ages with arbitrary precision at five rates through the horizon.
Check single and double reflection, rate composition, `every` inside/outside a
fade, aliases, endpoint neighbors and onset/follower agreement through release.

**Exit:** extend `player/session_model_wbtest.mbt` and scheduler properties
with an oracle that concatenates independently queried onset streams cut at
each accepted tick. Hold cuts fixed while repartitioning queries. Cover rests,
mid-note changes, simultaneous carry and fresh events, entry during a long
phrase, late additions, repeat seams, removal, paused A → B → A, supersession,
Ended replay, retime refusal and restart. Compare rejection to no edit including
effects and tempo. Independently census all roots after every step and exercise
the maximum distinct generations. Assert measured work fits each bound. Stop on
mutation before failure, stale reuse or allocation on a previously zero path.

## 4. Bind the grant to the transaction and the worker to the Draft

### Bind each cue to its player

Adopt the **player-bound Cue (session option D2)**. This decision concerns
the Player API, independently of the Phase 3 build/read package split.

- `Player::compile(input)` returns a `Cue` for that player without changing
  playback. Starting or replacing takes no second player. Reuse a held cue on
  its owner, but compile the input again for another player, even at the same
  format. A held cue does not freeze the comparison base or reserve voices.
- Keep `cue.score()` for read-only musical information. Neither that value
  nor a `Cue` is input to `Player::cue`. Accept caller-authored patterns and
  songs through a distinct `Content` type. Keep source diagnostics, static
  playback refusals and live replacement decisions distinct. Only a change
  requiring a new arrangement returns `RestartRequired`. Migrate CLI checks,
  offline rendering, examples, probes and browser callers together. Supersede
  the portable Mini score contract in [ADR-0030](../docs/decisions/0030-players-accept-scores.md).
- Derive the maximum window from the actual sample rate, block length and
  transport tempo limit. Freeze the pool layout at setup. Never lend mutable
  follower key arrays to callers. Catalog additions have a separate lifetime:
  preserve the required sample layout across held cues and sounding tails.

**Browser binding.** Create the writer and reader from one initialized profile
and a fresh arena. Bind them once, never per request. The worker publishes
only into its grant. The reader takes the pending transaction from its own
arena, never a caller-supplied image, comparison or slot. A decision consumes
the transaction; no reusable local Cue may pin a shared slot. Keep UI request
and run identities separate from storage ownership. Do not transmit a MoonBit
owner across Wasm instances or construct a Cue on the render thread.

### Return the owner and separate selection from execution (P1 + B1′)

`Cue::start()` returns its original Player. Skipping leading silence returns
that same Player and the skipped frame count. There is no independent Player
`Performance` handle. Starting a held cue restores its authored tempo; Play
after natural end uses the last effective tempo.

Bind music to one scheduler. Parse its duration into continuous, finite with
a reachable endpoint, or repeating with a period. Only a repeat constrains
subsequent tempo changes. Start, skip and replace take one opaque `Playable`
combining music with a fitting tempo, never an independent owner or tempo.
A finite end yields a replay selection at the clock's tempo without checking
fit again. A held repeat cannot use this path. Check these properties from
a sibling package as well as through Player.

Adopt **D2b** for the Player's private state. Player decides transitions;
Scheduler owns the advancing clock, entry ticks, carry and voices. Use
`Empty | Ready(selection) | Active(mut score~, mut paused~) | Ended(next, endpoint) | Fault(reason)`.
Only `Active` has a pause flag. It always has music. Report Playing or
Paused from that flag. Pause and resume change only the flag. A continuing
replacement changes the selection after the whole transition succeeds and
preserves the flag. Do not keep a separate optional active score or issue a
mutable run handle. The selection must not pin a second execution image.

While active, read effective tempo from the scheduler clock. A tempo edit
must fit the actual running music, including compiled repeats. At natural end
retain the exact endpoint and effective `Tempo` for replay. Leave the old
tails on their existing clock when changing the next selection or tempo.
Do not rebuild a playback object or recheck static fit at end or replay.

**Exit:** reject an active state without music at compile time. Exercise
held cues, pause, replace, tempo edits, end and replay in the command model.
At 48 kHz, change a 1/100-cycle song from 120 to 240 BPM after 128 samples:
it ends at sample 544. Compare stereo tails with an untouched player after
selecting a different song at 300 BPM, then replay both from zero. Measure
pause/resume, restart, replacement, natural end after a tempo edit **and**
the following Play separately on native and Wasm GC. The isolated D2b trial
avoided rebuilding the state on pause but moved work to replay. Keep the
state shape, not that reconstruction or the prototype's raw comparison API.

### Compile for one scheduler (C4)

Use one concrete adapter in `internal/score_program/session/local`. The Player
passes its `PatternScheduler` and a `PlaybackInput` to `local.compile`. No
caller supplies a destination, profile, compiled material, owner projection
or `Source` callback. Remove `Material.format`. Store the actual owner even
when formats match. Do not add a second identity check using session IDs.

1. The scheduler owns a Session with a frozen compilation profile and a run
   bound to its clock and block length. `owner.destination()` pairs that exact
   scheduler instance with its session in an opaque `Destination`.
2. The adapter obtains the destination once, calls `input.compile_for` with
   its profile and issues a `Candidate[PatternScheduler]` for that same
   destination and the resulting music. Return the adapter's opaque
   `Score` and Mini's `Compilation` metadata to the Player together.
3. `Score.at(tempo)` derives the owner from the candidate and checks fit
   and follower reservations. Only that owner can receive the resulting
   playback. Start and replace use the candidate's run. Keep the raw installer
   and cursor inside the evaluator. Never expose `read.restart(run, program)`.

**Enforce the trust boundary before erasure.** MoonBit `internal` visibility
admits siblings under `session`. In the prototype a new `session/scope` could
issue another player's material for its own destination. At 1,000 BPM a
128-frame admission replayed into 129 frames tripped `covers`; 128 into 128
rendered despite the ownership violation. Keep both as controls.

- Check the compiler's dependency graph. Only the `session` facade and
  `session/local` may import `session/internal/model`. The facade must not
  re-export `issue` or `profile`. Restrict raw core access to the builder,
  reader, session model and explicit test fixtures. Reject production imports
  of arbitrary-window fixtures. Inject a sibling import to prove the check fails.
- Keep Mini, the builder and `session/local` out of the scheduler's transitive
  dependencies. Resolve the prototype's failing [architecture](../scripts/check-architecture-boundaries.sh)
  and [score facade](../scripts/score_admission/check-boundary.sh) checks:
  account for Scheduler → session and Player → session/local, isolate test
  access and keep internal model names out of the generated scheduler API.
  Do not exempt the subtree or add a `mini/receipt` edge.
- Compile a positive control and negative fixtures through the actual facades.
  Reject rebinding a cue or score, forging a candidate, replacing its owner,
  injecting a callback, extracting the session and installing a raw program.
  Test import rejection separately from type errors. QuickCheck interleaved
  start, replace and process on two players with equal and unequal block sizes.
  Check both clocks and tempos, held cues and the actual comparison base after
  intervening edits. Preserve catalog prefix and fork tests, offline PCM parity,
  browser diagnostics and both render allocation audits.

### Close the query boundary and erase clock certificates

After the C4 checks pass, close the local cursor API and test it with `covers`
still present. Only then erase the certificates, before binding shared slots.
The compiler proves the domain once. Only the session can construct a query
in that domain. Do not ship a second image format or a checked fallback.

- Let the run own its preallocated cursor and query scratch. Derive the
  current interval directly from its clock and block length in `begin_window`.
  A format change starts a new session. Callers cannot
  supply independent `BlockFrames` or mix a cursor with another performance
  mid-query. Only the cursor derives material intervals. Confine arbitrary
  `query_entry` intervals to test and benchmark fixtures.
- Keep `common_grid`, `ClockPath::scaled`, intermediate overflow, growth and
  work bounds in admission. Reject unprovable paths before sealing. Remove
  `MaterialClock` (grid, cycles, whole and phase: ten words per occurrence)
  from the writer, size calculation and reader, and remove `contains` and
  `covers` from evaluation. Keep musical timing, query peaks, dynamic follower
  reservations, transport exhaustion and `project_span` failures.

For rate H Hz, the clock has T = 240,000 × H ticks per cycle. At most B
frames at up to 1,000,000 milli-BPM span at most B × 1,000,000 / T cycles.
Subtracting a lap preserves width, clipping can only shrink it, and a positive
section rate scales it by the same factor used in admission. Each intersection
obeys this bound even across multiple laps. The sweep bounds their combined
work. Reduced endpoint denominators divide the joint tick and placement grid
G (including repeat boundaries), then divide G / gcd(G, n) × d after scaling
by n/d. The transport horizon stays below 100,080,000 cycles before scaling.

**Exit:** use QuickCheck through admission and the production cursor against
an independent exact rational oracle. Check ordered intersections, width,
denominators and cycle bounds across formats, tempo changes, fractional rates,
one-tick clips, repeat seams, multiple laps and the last legal tick. Test that
foreign formats and oversized windows cannot reach evaluation. In the isolated
prototype, 129 frames at maximum tempo reached the unchecked evaluator for a
128-frame admission. Keep this negative control at the session boundary.
Recheck exact-fit accounting and zero allocations after erasure.

### Read sealed images with execution registers (D + P3)

Use one immutable image per score with slot-relative 32-bit word offsets.
First replace the [persistent Material array](../internal/score_program/internal/core/program.mbt)
in the local evaluator. Then bind the same evaluator to shared storage.
Local storage remains for native playback, tests and audition only as needed;
it is not a live browser fallback.

- Preallocate one descriptor per physical slot at session setup. Only the
  publication boundary can bind it to a new sealed image. Read a fixed number
  of header fields there. Never call the local builder, copy the image, scan
  all occurrences or allocate a wrapper to adopt it. A descriptor identifies
  storage, not a generation. No reference from a retired use may escape into
  the next one, including comparison rows and query scratch.
- Let the [PartCursor](../internal/score_program/internal/core/part_cursor.mbt) hold
  placement and clock registers for the current occurrence. Load its root and
  bounds only when it intersects the window. Reuse them across its members.
  Keep this borrow inside evaluation. A [Follower](../internal/score_program/internal/core/follower.mbt)
  retains its image and copies its own route and clock, never the cursor.
  Comparison-index placement is a separate decision.
- Allocate one fixed shared `WebAssembly.Memory` per session. Compute its
  equal initial and maximum page counts from the entire aligned arena,
  including control and transaction regions. Pre-create views on its buffer.
  Pass the memory to a small Wasm module that exports only `read(i32) -> i32`
  using `i32.load`. Link that export directly to the Wasm-GC evaluator's
  import. Translate slot-relative offsets to arena word indices once per
  access. Keep atomics on ownership handoffs, not immutable payload reads.
  Do not rewrite generated Wasm or ship a per-word JS reader.
- Require isolation and successful memory creation, sharing and module
  linking at startup. Do not gate on the global `SharedArrayBuffer`
  constructor: isolated WebKit 27.2 ran P3 without exposing it. Report a
  playback startup failure if setup fails and leave editing available.

In the 2026-12-13 isolated comparison, 128 followers reading Gain and Pan
took 36.2 / 47.0 / 43.0 µs with P3 versus 77.1 / 74.6 / 66.4 µs with the JS
reader in Chromium / Firefox / WebKit (median batch averages). The local
register and Material-array versions were within 0.1 µs on this workload.
Each engine also passed 128 P3 worklet handoffs. The timings cover evaluation,
not the full Player or audio deadline.

### Hand off one sealed image at a time

- Use the revised [Quint protocol](../specs/score-arena/arena.qnt) after the
  [Phase 3 proof gate](#prove-the-smaller-protocol-before-wiring-it).
  Reserve 131 physical slots (130 live plus one writable), **12.28125 MiB**
  for images, plus fixed control, request and result storage. The worker
  writes only slot `i` under `+i`, finishes the request and image, then
  atomically publishes `-i`. The worklet loads
  once per boundary, decides once and **only then** selects an unused `j`.
  Exclude all resulting live slots from the grant. At capacity, rejection can
  return `i`. Never wait for another spare, spin, retry on timeout or allocate
  message wrappers for submission and acknowledgement.
- Start at `+1` with no base. Write the result and one current slot ID (zero
  for none) before publishing `+j`. On rejection or expiry keep the previous
  base. Read it only after acquiring the grant. Finish the typed comparison
  before publishing the request. No row survives the decision. No live set
  crosses to the worker. No command outside this protocol can change the base.
- Use serialized worker tasks to collect results without blocking edit delivery.
  Cancellation clears comparison progress but preserves the grant and base.
  Do not read images or the base while waiting. Keep request IDs,
  Draft versions and the signed grant distinct. Report protocol corruption as
  session failure; do not convert unknown outcomes to a no-op. Exercise real
  payload ordering beyond the abstract model, including reuse of the same slot.
- The document worker owns the mutable Draft, projections and source diagnostics.
  The graph worker compiles an immutable revision for its own arena. Both use
  `browser_authoring/`. Editing survives missing isolation and graph failure.
  Preserve ordered edit deltas and source epochs.
  Coalesce only unstarted compilation, resolve superseded requests explicitly,
  bound the edit backlog and require explicit resynchronization on lost history.
  Keep static vocabulary generation in `web/live/scripts/sync-assets.mjs`.
  Bind playback preparation to the format reported by the initialized player.

**Exit:** compare local and shared evaluation after relocation and dirty slot
reuse, including exact spans, origins, controls and followers after cursor
reuse. Instrument release builds for zero new Wasm-GC constructions during
binding, swaps, queries and follower transfers. Exercise real shared memory
and helper linking in all three worklet engines, including startup failure.
Replay generated protocol traces through the adapter and compare
outcomes, bases and ownership with the model. Test exact fit and a one-word
overflow of the complete 96 KiB image, including metadata on a reused slot.
Exercise first and last slots, a shorter Loop over dirty predecessors, a Song
after a Loop, same-slot rejection, immediate reuse after Restart and playback
advancing during comparison. Test worker loss before/after
publication, expiry, late ACK, duplicate processing and stale views. A stopped
compiler cannot reclaim its grant. Playback can continue. A replacement
session gets a fresh arena. Stop if the implemented protocol needs extra shared
states; revise and recheck the model before proceeding.

### Phase 4 evidence (2026-12-14)

- [Sibling compilation and dependency checks](../scripts/score_admission/check-boundary.sh)
  and [interleaved player commands](../player/interleave_wbtest.mbt) cover
  ownership, including equal formats and 128 versus 129 frames. An isolated
  rational oracle matched 59,904 windows across 117 admitted images.
- [Kernel checks](../scripts/score_admission/check-kernel.sh) compare relocated
  spans, source identities, controls and retained routes after cursor reuse.
  The [arena check](../scripts/score_admission/arena.mjs) pins 129 generations
  plus the current score and checks 1,000 generated decisions against the
  single-base and live-reader rules. Instrumentation counted zero Wasm-GC
  constructions in the measured evaluator and handoff. This does not extend
  to local Player commands, PCM rendering or JS runtime activity.
- [Worker and worklet tests](../web/live/tests/score-arena.spec.ts) passed in
  Chromium, Firefox and WebKit with 145 publications per engine, failed
  linking before the first grant, worker loss, late results and edit credit
  exhaustion. These exercise score queries, not the production PCM path.

## 5. Switch all browser consumers in one release

### Commit one Player selection (D3)

The sealed Program **is** the candidate. Player owns one private preallocated
selection and decides the transition. Scheduler owns the actual clock, entry
ticks, voices, carry and work reservation. Arena owns storage and grants;
it takes the post-decision reader census from Player and Scheduler. No second
selection, parallel playback state or externally retainable shared Cue. Local
Cues remain replayable on their own Player.

1. At the block boundary, preflight directly from the publication against the
   [current session](#plan-the-transition-before-mutating-playback). Resolve
   expiry, Fault, `RestartRequired`, all fit failures and resource limits
   before changing any live field. Keep two **entry tick tables**: build the
   inactive one while reading continuing entries from the active one.
2. Commit the selection, settings, clock changes, deadlines, tick table and
   reservation in one infallible step appropriate to the transport state.
   Never let voice or carry bindings follow the mutable selection: retain
   their original immutable images directly. Rejection and expiry leave the
   base, settings, readers, clock and reservation untouched.
3. Census the resulting roots and return the grant. Ended closes the query,
   not the last batch. Drain it once on the next advancing block unless
   replay, accepted Restart, reset or fault clears it first. It remains one
   generation, so the [131-slot bound](#bound-each-image-and-count-distinct-live-slots) holds.

**Integration gate:** at 48 kHz, 120 BPM and 128 frames, use a finite part
starting at 255/192000 cycles and lasting 1/192000 with a dynamic pan. Expect
Ended with no dispatched hit after block one. Select 300 BPM, keep the old
clock at 120 and deliver exactly one old hit at sample 128. Check offsets 254
and 256 as controls, plus replay before drain and repeated edits with reuse.
Compare PCM, positions, onset identities and decisions against local playback.
Instrument preflight, commit, refusal, expiry, restart, end and replay separately.

### Keep decisions allocation-free (C)

- C1: allocate state tokens once per Player. They refer to one private selection,
  never a slot-specific session. Empty holds no candidate. Record the end sample
  and exact musical position before releasing the query. Replay uses the last
  effective tempo unless another score or tempo has been selected.
- T2: use the first two image words for authored milli-BPM and the inclusive
  tempo ceiling. For repeats, compare the exact period with the block span
  using high and low product halves, at most 20 comparisons at compile time.
  Other scores allow 1,000,000 milli-BPM. Keep the exact finite endpoint
  separate from its ceiling tick. Never construct a rational for a live edit.
- Direct: DSP owns scalar registers, derives coefficients locally and changes
  delay taps once for a combined settings/tempo edit. Cache centered pan on
  reset. No sample-rate-specific DSP coefficients in the published image.
- Use a payload-free decision enum on the worklet. Translate outcomes only at
  the boundary. A broken session is distinct from an ordinary refusal.

Gate the production path with instrumented Wasm and native allocation checks,
integer-oracle properties, and repeated edits across all grants. Measure the
transition separately from existing PCM view costs. The isolated comparison
is evidence for the representation, not a substitute for this gate.

### Migrate browser callers together

- Replace `PlaybackController.update`, scheduler source messages and the
  UTF-16 playback buffer exports, including `player_update_input` and
  `player_restart_input`, with the private arena adapter. Keep Play/Pause and
  controls independent of compiler progress. Keep graph exports intact. Migrate
  `browser/moon.pkg`, export definitions, `browser/internal/playback_host`,
  browser probes, allocation audits, benchmarks and all test fixtures together.
  Check `web/scheduler-probe-processor.js`, `scripts/measure-playback-api.cjs`
  and `scripts/bench-sample-copy/` as well as production callers.
- In `audio.ts`, `playback.ts` and `playback-protocol.ts`, separate Draft,
  playback run and audio graph session. A warm Stop currently suspends the
  graph. Invalidate the run before suspension, settle UI promises without an
  ACK and keep the same grant state if the same worker and graph survive.
  Fence the old run before processing any pending publication on resume, even
  if the worker publishes late. Never reset the control word on resume. Use a
  separate run invalidation signal visible at the block boundary; do not infer
  causality from different ports. Final disposal detaches the whole session.
- Route typed compiler failures, player refusals, expiry and session loss
  separately. The worklet orders decisions and records the adoption sample.
  Use that order for snapshots when a Play/Pause overtakes compilation; request
  IDs correlate replies, not execution order. A stale draft may still be accepted
  in the same run but cannot replace current diagnostics. Never auto-restart.
  Keep onset and signal location versioned and independent of the result field.
- Remove pending/skipped material counters and notices from receipts, snapshots,
  UI, harnesses and exports. Do not return constant zeros. Distinguish an edit
  awaiting admission from acceptance at a sample and actual audible events.
  Preserve old source attribution for tails. Update CONTEXT, technical reference,
  Mini, scheduler and browser contracts and supersede the affected decisions
  in ADRs 0024, 0025 and 0033 alongside the cutover.
- Move `audition-worker.ts` to the same compiler and executor with private
  storage, separate from live grants. Update build assets, workers, types,
  docs, changelog and affected ADRs. Review `.mbti` and the deliberate export
  diff before `scripts/check-browser-abi.sh --update`. Delete obsolete paths,
  including source-based probes; no shim, dual runtime or feature flag.

**Exit:** browser tests cover initial play, immediate update, invalid edits,
restart-required, explicit restart, Pause during compilation, Stop during a
publication, rapid Stop/Play with a suspended graph, interrupted startup,
worker crash, late results, audition during playback and missing isolation.
Search production bundles and source for removed exports and messages. Stop
if an old run can affect the next one or an outstanding UI request can hang.

### Phase 5 evidence (2026-12-14)

- The [production checks](../scripts/score_admission/transitions.mjs) measure
  decisions, Pause, Play and replay separately from PCM. Instrumented Wasm
  counted zero constructions on those paths, including slot reuse and carry
  at offsets 254, 255 and 256. Existing render ceilings still apply to PCM.
- The [arena test](../scripts/score_admission/arena.mjs) collects each decision
  inside the notification callback. Returning the grant after notification
  let a browser receive a receipt before the decision was readable.
- The [graph lifecycle tests](../web/live/tests/audio-lifecycle.spec.ts) let
  Pause overtake compilation, suspend with a published score, then Stop and
  resume. The old request expires without changing the base. Compiler failure
  retires the graph; Retry starts with a fresh arena and the same document.

## 6. Demonstrate the complete path before release

**Decision (D): separate resource bounds from real-time qualification.**
The compiler and Player enforce a vector of limits: image storage, live
readers, query work, dispatch, carry, voices and control evaluation. Keep
[existing composition rules](#seal-query-peaks-in-the-worker), including
the shared onset and follower budget. For the same score, format, pool
layout and playback state, machine speed, GC and timing history must never
change the decision. Do not introduce a device benchmark at admission or
collapse unrelated costs into one weighted number.

Qualification asks whether reachable combinations of those resources fit
the audio budget on a named browser, device and format. A valid clock, a
graph that opens and a configuration qualified for real-time playback are
three different claims. Start with 44.1 and 48 kHz at 128 frames. Exercise
other supported formats, including higher rates where available, and report
each separately. An unmeasured format stays unqualified; this adds no runtime
rejection or fallback.

### 6A. Establish what the probes measure

**Decision (E, sparse E2 with frame discontinuities).** Keep execution
records, elapsed time and structural work independent. The probe has its
own build, outside the production ABI, score arena and ownership protocol.
No runtime switch, shared timer thread or per-block messages.

- Give the editor, document worker, compiler worker and worklet separate
  bounded single-writer records. Distinguish editing, applying an edit,
  submission, compilation, publication, decision and UI delivery. Join by
  graph, run and request, never by arrival order across ports or slot number.
  Supersession, compilation failure, expiry and a discarded receipt are
  different outcomes. An edit need not produce a submission.
- Number actual callbacks from zero per graph. Record the first block, each
  decision and each departure from `previousFrame + blockSize`, once even
  when they coincide. Preserve the initial frame and final counts. A frame
  jump is evidence about the audio clock, not a missing callback. Keep counts
  local until capture ends. No dense history or periodic checkpoints.
- T1: time the outer callback once, including sample ingestion, decision,
  receipt, DSP, observations, status and output copy. Join its ordered trace
  with the worklet record offline. Check nested script intervals and count
  port handlers separately. This gives an **upper bound** on adoption.
  T2: isolate the release reader from publication load through grant return,
  without notification. Report clock resolution and execution environment;
  this is an algorithm measurement, not worklet time. T3: matched nearby
  blocks can explain incremental load, never establish an adoption duration.
- Pair production and recorded runs, each with and without external tracing
  where supported. Keep instrumented Wasm out of timing trials. Replay the
  same images at the same blocks and compare PCM, observations, decisions
  and state. Count adoption separately from `player_cycle_position()`
  in receipts and status. Separate graph initialization from first adoption.
- Missing, duplicate, ambiguous, overflowing or truncated evidence cannot
  qualify a run. Unavailable clocks stay unknown; a coarse zero is not a
  duration of zero. Require evidence that source decoding, parsing, lowering,
  compilation and cue construction stay off the worklet. Live preflight
  stays there. Do not infer absence from a sampled stack alone.

Run `npm --prefix web/live run measure:playback -- chromium 48000` from
the repository root. Repeat with `firefox` and `webkit`, and at `44100`.
Set `MOONDSP_VIRTUAL_AUDIO=1` for Chromium without hardware. The
[runner](../web/live/scripts/playback/run.mjs) prints the evidence directory.
Each trial owns a fresh graph. `summary.json` separates the isolated page
from callback bounds and paired deltas. Only Chromium supplies the external
trace here. These short trials check the instruments, not release fitness.
The [allocation gate](../scripts/check-render-allocations.sh) exercises the
[replay control](../web/live/scripts/playback/replay.mjs) and corrupt logs.

**6A complete (2026-12-15).** The [release check](../scripts/score_admission/check-release.py)
reproduces the stripped binaries byte for byte, then requests named WAT from
the same links. The local player is the positive compiler control. The runner
also resolves the shipped JS worklet entry in isolation: only the reader side
of the shared arena module is reachable. A separate `lifecycle.json` records
supersession, invalid source, Stop after publication, expiry without delivery
or base change, and a successful restart on the same graph. Keep its forced
suspension out of timing data. Chromium 159, Firefox 159 and WebKit 27.2 passed
at 44.1 and 48 kHz in the orb. Chromium used virtual audio and reported
underruns; these checks do not establish hardware headroom.

### 6B. Check reachable transitions against the bounds

Generate a history, candidate and command together. Bias QuickCheck toward
exact limits and one step either side. Save seeds and minimized witnesses.
Count actual work against each reservation. Do not assume independent peaks
can coincide, or add their independently measured percentiles.

| Transition | Work to exercise in the same block |
|---|---|
| Playing → Replace | Old releases on distinct images, carry, fresh starts, followers and tempo changes |
| Playing → refusal or expiry | Decision followed by the full old render, unchanged PCM and clock versus no edit |
| Empty or Playing → Restart | Reset, first dispatch, effects and first render |
| Paused → Replace → Play | Retained ages, deadlines and resumed voices |
| Ended → Replace or replay | Final carry drains exactly once or replay clears it |
| Stop → resume | Late publication expires without changing the comparison base |

Align sample loading, observations and periodic status with heavy blocks.
Compare accepted transitions with local playback. Extend counted release
probes through idle polling, adoption, refusal, expiry, restart, release and
result publication. Require identical musical output with and without probes,
zero new Wasm constructions on adoption, unchanged native and Wasm strict-zero
paths and no relaxation of existing PCM allocation ceilings.

**6B complete (2026-12-15).** The replay compares every stereo sample and block clock
with a [local player](../scripts/score_admission/reference.mbt) that never sees
refused or expired requests. For the specific `fan` fixture, 73 layers play,
74 reach the live evaluation refusal, and 75 fail query expansion before
publication. These are witnesses, not general layer limits. The 73-onset
restart shares a callback with a full sample chunk and a status report.
The [transition probe](../scripts/score_admission/transitions.mjs) crosses
127, 127.5 and 128 samples with pause/resume and three replacement tempos,
checking both pitches, dispatch order and subsequent follower observations.
At sample 384 another replacement changes tempo with three releasing
images, a carried onset from 383.5 and a fresh one at 384. Four source
epochs remain observable in the next block.

The [history property](../player/session_model_wbtest.mbt) (seed 570)
distributes 22 dynamic gains across three to seven images and varies the
candidate, Pause and Restart. The reduced witness `([], 0x27, false, false)`
exposed a mistake in the test oracle: moving a gain one level deeper adds
two reserved reads. The shared regression keeps both layouts. With five
old images the same 145 controls can reserve 8,191 or 8,193 reads including
the old followers. Only the first replacement fits. With six images the
shallower layout fits exactly at 8,192. Restart admits both layouts.

Run `scripts/check-render-allocations.sh` to compare release, allocation-counted
and [work-counted](../scripts/score_admission/check-work.mjs) playback. The
last build adds probes only in a disposable copy. It checks calls, passes,
emissions, events, depth, onset reads, per-pool follower reads and dispatch
attempts across 110 windows, seven with both carry and fresh dispatch. The
old followers consumed all 71 and 72 reads reserved for them in the accepted
boundary cases. The combined values above are reservations, not measured
simultaneous peaks or timing guarantees. No additional admission rule.

### 6C. Measure cold and sustained headroom

**Decision D: judge continuity, headroom and responsiveness separately.**
Treat adoption p99 ≤ 10% of a quantum as a diagnostic reference only. T1
includes DSP and can only bound adoption from above. Never use T2 or T3
as a substitute. Measure complete callback elapsed time against
`frames / sampleRate`. Provisional headroom targets are p99 ≤ 60% and
p99.9 ≤ 80%, not physical deadlines. Count exceedances of 60%, 80% and
100%, consecutive runs and maxima separately per trial and transition.
Keep initial graph work, first acceptance and subsequent callbacks separate.
Acceptance is not proof of audibility: measure startup and resume latency,
preservation of the opening notes and actual output continuity separately.

Pilot without preparation. Randomize release/recorded and plain/traced
trials with a recorded seed. Compare no edits, equivalent republication,
musical changes, restart, refusal and first use during playback. Confirm
decisions rather than counting editor actions. Distinguish fresh processes,
fresh graphs in reused processes and first use on an existing graph.
Use separate GC/JIT traces for diagnosis, never for qualification.

Before qualification freeze device, engine, format, inputs, trial counts and
thresholds. Start planning with 30 independent starts or first uses per
condition, 100,000 steady callbacks over at least 10 trials and 3,000 events
per common transition across trials. Preserve trial boundaries for uncertainty
estimates. Never infer p99.9 stability from three tail observations in 3,000
swaps or dilute rare swaps with idle blocks. Missing telemetry, clocks or
insufficient coverage leave the corresponding claim unqualified.

Run Chromium, Firefox and WebKit without warmup first. Separate startup,
first sound after rests, first use of instruments, samples, signals and
effects mid-run, steady playback and the transitions above. Record CPU and
elapsed time, lazy compilation, GC and scheduling stalls where observable.
Distinguish a callback exceeding one quantum, a gap between callbacks and a
device underrun. Investigate every overrun, including in no-edit controls.

**Chromium virtual-output measurements (2026-12-15), not qualification.**
The [ordinary traces](../docs/performance/2026-12-15-playback-headroom.md)
matched onset frames in 360 cold starts at 44.1 and 48 kHz. With a one-second
rest, eight of 60 first notes exceeded a quantum, six even in thread CPU.
All 300 immediate opening callbacks exceeded a quantum. In 20 separate
sessions the 200,000 steady callbacks and 18,000 decisions met the provisional
percentile targets, with nine and seven elapsed overruns respectively.
Retain both opening cases as 6D controls. Check output, opening-note
preservation and resume latency on a device. Keep heavy-transition tails
and browsers without callback telemetry unqualified.

### 6D. Change only what a failing case justifies

**Decision P6-C, F1 + G2.** On each new Live graph, send only the compiled
Wasm module to a short-lived worker before constructing the worklet. Play one
default note in a fresh instance with a local Player, empty sample store and
fixed 48 kHz / 128-frame context. Discard the worker on success, failure,
cancellation or startup timeout. Failure stops opening; retry starts fresh.
Never repeat on resume or edit. Only compiled code can be reused. No live
arena, sample bank, compiler epoch or musical state crosses this boundary.

F1 presents a read-only first restart to the ordinary score channel. Keep
the four descriptor reads beside `incoming`, not a second way to select a
Program. G2 checks in the complete image and executable length. Regenerate
from `note("60")` and the standard voice layout using the JS target without
an existing browser Wasm; require exact regeneration in CI. The rehearsal
format is private and independent of the device. Compare its entire stereo
block and clock with normal playback. Repeat the live differential replay
for PCM, clock, origins, carry, ages, noise and effect tails. Charge startup
separately and keep immediate and delayed first sound as distinct controls.

**Implemented, qualification open (2026-12-15).** The [JS generator](../browser/warmup_note/main.mbt)
uses the real browser score writer. The [boundary check](../scripts/score_admission/check-boundary.sh)
compares its formatted output with the checked-in image. The live replay
matched the unwarmed reference at both rates. In the [short repeat](../docs/performance/2026-12-15-playback-headroom.md#a-private-first-note-reduces-cold-work-but-leaves-graph-startup-exposed),
one of 30 immediate openings and none of six delayed openings exceeded a
quantum. Investigate the first empty callback separately, along with the
steady CPU overrun at 48 kHz. No change to admission or supported formats.

**D2: bind the signal source at onset (implemented).**
Implement the [follower lifetime](#retain-only-the-signals-a-voice-still-reads)
without looking up a source by voice index on each update. The scheduler
owns each physical `NoteRow` and its `Follower`. At setup, build one opaque
`@moondsp.FollowSource[K]` per row. `FollowSource::bind` binds both key selection
and sampling to the same source. `VoicePool::note_following` selects it from
the incoming note. Keep score images, clocks and row identities out of `voice`.
Pattern and CLAP use their own per-key readers. Each voice evaluates only
its selected reader kind, in the original order of the compact destination
indices. Never allocate callbacks during dispatch or render.

- On successful onset, transfer the row with its binding and retain the
  source only for a nonempty set of followed keys. Rejection leaves the old
  voice untouched. Release keeps its source. Disconnect the old reader before
  retiring or rebinding its row on completion, steal, silence or takeover by
  another reader. Keep release tails and pending carry in the live image census.
- Make `PatternScheduler::reset_transport` silence all voices **before**
  retiring bindings and resetting the clock. Remove `reset_transport_and_silence_voices`
  and migrate callers in the same change. This changes the public reset
  contract. Preserve tails and carry across Replace; do not route it through reset.

Keep the following checks in the repository with the implementation:

1. Run [binding.qnt](../specs/score-arena/binding.qnt) in the [arena checks](../specs/score-arena/check.sh).
   Distinguish physical rows from shared images and model silence and retirement
   as separate steps. Require reachable shared and fully occupied states, and
   counterexamples for premature reset or release, destructive refusal, stale
   steal, foreign source, row aliasing and omission of either tails or carry.
2. Use QuickCheck to alternate bound, per-key and static notes on one slot,
   including rejection, release, steal and silence. Check reader identity,
   evaluation counts and values. Reset a sounding compiled signal and require
   silence. In a test build only, compare source identities across all pools
   before each retirement or rebind. Reversing reset order must fail this check.
3. Repeat 6B and 6C, including differential replay at 44.1 and 48 kHz, the
   8,191/8,192/8,193 evaluation boundary and per-block construction counts.
   Run both render allocation checks and the CLAP allocation and PCM controls.
   Account for setup separately. Do not add a render-time lifetime scan.

The isolated D2 trial (2026-12-15) exhausted 321,960 distinct model states
and detected all eight mutations. The Wasm probe found no retained source in
15,093 checks and caught reversed reset order in window 3. Compared with D,
setup added 1,153 constructions, with unchanged per-block counts across 1,536
blocks at each rate. Both variants exceeded one quantum on all six initial
empty callbacks at 48 kHz. D2 addresses ownership, not cold-start qualification.

**6D complete (2026-12-15).** The [integrated repeat](../docs/performance/2026-12-15-playback-headroom.md#binding-at-onset-reduces-setup-work-but-not-enough-for-the-first-callback)
compares D2 with the previous shipping path in this worktree, not the isolated
variants. Graph construction fell by 5,248 Wasm constructions. The 6B work
and lifetime checks passed. The short 6C repeat preserved all opening frames;
all 36 first empty callbacks still exceeded a quantum. This happens before
score adoption. Keep it visible in 6F and do not tighten admission to hide it.

Only a reproducible, reachable combination that still exceeds the budget
justifies proposing a new deterministic composition rule for those specific
resources. Preserve the failing input as a regression case, test the boundary
and rerun the shipped examples. Review changes to admission or supported
formats explicitly. Never silently drop notes, disable effects or switch
executors to pass. Repeat 6B and 6C after any change.

### 6E. Separate sustained edits from sustained adoption

**Decision D: local bounds, offline reconciliation.** Use the 6A single-writer
logs for finite histories. Keep high-water marks at the queue owners. No new
production messages, public counters, shared event queues or forced collection
of the last grant. Test automatic coalescing independently of the compiler
mailbox. Join edits to confirmed drafts and requests to terminal outcomes;
count acceptance at the decision, not at submission or UI delivery.

Drain the document, playback and retained resources separately. A final invalid
draft or refusal must leave the old score intact. A returned grant can remain
uncollected until the next submission. Test stop and late replies separately.
Model ownership and eventual settlement under fair progress in Quint. Test
generated histories against an independent oracle, including corrupted records.
Run memory diagnostics apart from timing. Use equal quiet windows and no-edit
controls; distinguish observed heap trends from structural limits and mark
unobservable quantities unknown.

Replay the issue corpus and run four distinct workloads: 3,000 timed editor
edits through normal debounce, sustained real compilation, 3,000 confirmed
adoptions, and overload faster than the compiler can consume. Count inputs,
superseded requests, compilations, failures, publications and decisions by
outcome. Reconcile outstanding work after drain. An edit or receipt alone
does not count as adoption.

Repeat full and near-limit runs with long tails and concurrent sample loads.
Track live slots and bytes, queue high-water marks, Wasm constructions, JS
allocation rate, worklet GC overlap and renderer memory after equal quiet
periods. Compare repeated runs against no-edit controls. Distinguish retained
live data from allocator capacity, JIT code and process RSS.

**6E complete (2026-12-15).** The [pressure runs](../docs/performance/2026-12-15-playback-pressure.md)
accounted for 3,000 timed edits, 1,000 corpus compilations, 3,000 accepted
decisions at each rate and 6,000 burst submissions. Both draft limits required
explicit resynchronization. The [mailbox model](../specs/score-arena/mailbox.qnt)
checked settlement across 8,544 distinct states. Replays matched at both
rates with zero Wasm constructions before grant return. The memory trials
do not establish a leak-free steady state. Keep the renderer RSS difference,
startup discontinuity and virtual-output underruns visible in 6F.

### 6F. Qualify each measured profile

**Decision E: separate the implementation contract from device qualification.**
For each build, retain the 6A–6E evidence for compiler isolation, musical
equivalence, determinism, ownership, resource bounds and allocation limits.
Reuse it only for the artifacts, formats and cases it covers. A violation
blocks release regardless of device performance. For each playback profile,
report output integrity and continuity, headroom, responsiveness and sustained
stability independently. No aggregate score, runtime benchmark, fallback or
change to admission. Keep the evaluator outside the production ABI and render path.

#### 6F-1. Freeze the claims before measuring

**Decision E: a fixed schedule and independent evidence.** Write the planned
trial IDs, inputs, artifact digest, environment, capture method and criteria
before the first measurement. Match observations one to one against that
schedule, never against a count inferred from surviving files. Do not reuse
old captures or mix campaigns, diagnostic traces or profiles. A duplicate
cannot fill a missing trial. Keep the plan and raw captures for offline replay.

Separate invariants (one verified counterexample suffices), distributions
(a complete trial) and comparisons (matched conditions). For sustained
headroom require each of ten fresh processes to pass separately. Within
each trial allow at most 100 of 10,000 steady callbacks above 60% of a
quantum and 10 above 80%. Allow at most three of 300 above 60% **per**
transition: Replace, RestartRequired and Restart. Equality is within budget.
Use nearest ranks for reporting and integer exceedance counts for decisions.
Never pool trials. Track consecutive quantum overruns on the original
timeline as well as within phases. Do not infer output loss from either.

Identify the build, browser version, OS, device, output route, observed sample
rate and block size. Separate virtual output from hardware. Fix inputs, trial
counts, thresholds and required observations per claim before the final runs.
Choose startup, resume and edit latency targets as product requirements;
leave those verdicts open until the targets are set. The startup timeout is
not a latency target.

Reconstruct each history offline using the 6A joins. Only complete evidence
for the claim can produce a percentile or a pass. Return one of three results:

- `Fail(witness)` for an independently established violation, even if other
  evidence is missing. Preserve the smallest reproducible case.
- `Pass(evidence)` when every required observation and criterion holds.
- `Inconclusive(missing)` for unavailable clocks, incomplete histories,
  inadequate coverage or unspecified criteria. Never substitute zero.

Use generated tests for the pure evaluator. Removing evidence cannot create
a pass. Adding successful trials cannot erase a confirmed violation. Reordering
independent trials preserves the result. Idle blocks cannot dilute transitions,
and different profiles cannot supply one another's missing evidence. Test
thresholds exactly and immediately above them. Repeat the 6A replay control
whenever probes change.

**6F-1 complete.** Run `MOONDSP_VIRTUAL_AUDIO=1 npm --prefix web/live run measure:playback -- chromium 48000 sustained`.
The [runner](../web/live/scripts/playback/run.mjs) writes `plan.json` before
opening the first page. Keep the printed directory, including `recorded/`
and `session-*.json`. Replay with `node web/live/scripts/playback/qualification.mjs <directory>`.
The [tests](../web/live/scripts/playback/qualification.test.mjs) compare
exceedance counts with sorted nearest ranks and exercise missing, conflicting
and cross-profile evidence.

Evaluator check, Chromium 159.0.8154.6, virtual output, 48 kHz, 128 frames:
all 9,010 decisions matched. All four headroom claims failed. In trial 1,
21 steady callbacks exceeded 80%, and four RestartRequired and eight Restart
callbacks exceeded 60%. In trial 4, six Replace callbacks exceeded 60%.
Pooling Replace would have hidden that failure (22 of 3,000). The longest
overrun streak spanned seven callbacks. Other work ran on the same host;
these observations neither identify a cause nor establish device continuity.
Keep the criteria unchanged for 6F-4.

#### 6F-2. Preserve the first sample at the output

**Decision E2: separate waveform evidence from timing evidence.** The
[test-only tap](../web/live/tests/arena/tap.js) reads one stereo edge because
the scheduler now feeds the destination directly. It copies into a fixed,
append-only buffer with integer context frames. Read after suspension. Require
both channels for the entire interval, starting at the recorded onset. Missing
coverage, overflow or ambiguous alignment is inconclusive. Never align by best
waveform fit. Keep delayed receipt delivery diagnostic only. Do not use the tap
for 6F-4 timing or 6F-5 device evidence.

**Confirmed defect, isolated Chromium 159 trials, virtual output, 44.1/48 kHz.**
`note("64 ~ 64 ~").attack(0.001).hold(0.005).release(0.002).pan(0.25)` produced
identical attacks one second apart before the old output gain.
The receipt-driven fade silenced the first in
2/8 P3 trials and attenuated it by 33–50 dB in the others. Delaying delivery
by 120 ms silenced it in 8/8. The existing analyser without tap or tracing
also observed silence in 1/8 and 25.76 dB attenuation even with a zero-frame
ramp delay. Fixed-schedule output matched bit for bit with and without the tap;
the tap's first callback reached 18.67 ms. These are diagnostic observations,
not device failure rates.

**Decision E: separate Pause from ending a run.** Preserve the player's first sample
and authored envelope. Receipts report decisions and never open the output.
Keep [musical state](../player/player.mbt) in Player, graph lifetime on the
page and the run boundary in the worklet. On a run change retire the old
selection before a new transport command, publication decision or render.
Return to Empty, including the channel's reusable selection phase. Release
old voices, carry and effect history without resetting the arena grant, the
compiler's comparison base or the sample bank. Service expired publications
even while silent. Never treat a new run's first update as a continuation.

Close immediately, without a release block, timer or worklet acknowledgement.
The page can suspend before the worklet sees the fence. A release would need
the page to wait for another callback, which suspension can prevent. Pause
still freezes musical time and outputs silence. Investigate any smoothing of
Pause, Resume or Restart separately from session lifetime. The [session
contract](../docs/browser-api-contract.md) has no fade command. The worklet
sets the live level before readiness; the first block cannot race a port message.

**6F-2 complete, 2026-12-15.** Run `MOONDSP_VIRTUAL_AUDIO=1 npm --prefix web/live test -- playback-waveform audio-lifecycle`
and `scripts/check-render-allocations.sh`. The [waveform tests](../web/live/tests/playback-waveform.spec.ts)
matched local Player PCM throughout both attacks and the intervening rest
in Chromium, Firefox and WebKit at 44.1 and 48 kHz, with normal delivery and
120 ms delay. Chromium and WebKit also matched fixed-frame destination PCM,
onsets, signals, arena and receipt with and without the tap for the attack,
continuous effects and 73 followers. Firefox lacks offline suspension.
The [release replay](../web/live/scripts/playback/replay.mjs) covers concurrent
sample ingestion, expiry, idle cuts, stale transport and fresh-run equivalence.
In a separate seeded replay, 320 histories per rate per build (release and
counted) matched the first 16 stereo blocks of fresh playback, including
Paused and Ended histories. All 640 counted stops constructed zero Wasm objects.
The [run model](../specs/score-arena/runs.qnt) checked 217 states and caught
eight injected faults alongside the [mailbox model](../specs/score-arena/mailbox.qnt).

The separate Chromium 48 kHz check completed on rerun. The first trace was
inconclusive: an inner span ended 1 µs after its enclosing span. Keep the
nesting check strict. The rerun's untraced release controls reported 16
virtual underruns for the pattern and 11 for Light Orbit. These observations
do not qualify callback deadlines or physical output.

#### 6F-3. Separate retained state from memory capacity

Investigate the [6E RSS difference](../docs/performance/2026-12-15-playback-pressure.md)
over repeated equal windows returning to the same musical state. Cycle through
all 131 slots several times at fixed image size. Compare repeated and varied
scores, editor and direct session updates, and no-edit controls. Measure live
images, worker retention, page heap, JIT and renderer RSS separately where
observable. Check for sustained growth and degrading service time after first
touch. A plateau in page heap alone cannot clear worker retention; an RSS
increase alone cannot establish a leak.

**6F-3 complete (2026-12-15).** The [retention study](../docs/performance/2026-12-15-playback-pressure.md#phase-6f-3-one-live-image-after-each-restart)
reconciled 6,599 accepted requests across seven conditions. Structural replay
found one 760-byte live image after every restart through eight slot tours.
Two series of compiler heap snapshots showed stable object and array counts
from 300 through 7,200 updates. V8 metadata continued to grow. The relative
RSS gap remains partly unattributed; no reproducible score retention defect
or sustained compiler slowdown warranted a runtime change. Measure the small
late increase in editor request times independently in 6F-4.

#### 6F-4. Measure the final build's headroom and responsiveness

**Decision E2: share the trial plan, not the clocks.** Separate callback
headroom, operation response, first rendered block and musical effect. Freeze
the build, profile, inputs, trial IDs and criteria before capture. Compare
release and recorded builds with and without tracing in balanced order.
Label each result by its actual observation method. Bit-identical replay
does not transfer timing verdicts between builds. Keep GC/JIT diagnostics
out of qualification. No new worklet probe, ACK, clock synchronization,
status cadence, ABI or admission rule.

Use integer microseconds on the page and local durations in the compiler.
Bound adoption between submission and receipt for the same run and request.
Receipt does not bound completion of the render. For Play or Resume, a later
Playing status more than one block ahead, before the next command, bounds
the first completed block. Independently identify that block in a complete
external trace by the first score decision or a unique transport handler,
checking elapsed blocks against player position. Ambiguous joins leave that
observation open. Resume requires neither a new score nor a new onset.

Represent a direct measurement by equal endpoints. For a fixed roster,
count lower bounds strictly over budget to prove failure and upper bounds
strictly over budget to test success. Missing evidence cannot yield a pass.
Report intervals without a verdict where no product target was approved.
Compare full replacement and one-character edits of the same material in
both orders. Match the confirmed draft version through debounce and submission.
Keep refused, cancelled and superseded edits out of accepted latency samples.
An accepted version can own no onset before the next replacement. Use frame
positions for musical checks, the separate 6F-2 waveform study for PCM and
6F-5 for physical output.

Resolve reproducible defects from 6F-2 and 6F-3 before the final campaign.
Repeat the affected contract checks after fixes. Use the [6C trial design](#6c-measure-cold-and-sustained-headroom)
with the shipping warmup policy. Do not pool earlier builds or diagnostic
traces. Check p99 against 60% for steady playback and common transitions,
and p99.9 against 80% for steady playback only. Investigate every quantum
overrun, including consecutive overruns and no-edit controls. Keep the cold
empty callback separate. Distinguish service time, scheduling gaps and device
underruns. A quantum overrun alone proves neither output loss nor its cause.

Measure play and resume through graph readiness, acceptance, scheduled onset
and post-gain output. For edits separate draft confirmation, debounce,
compilation, adoption and the next musically affected event. Preserve intentional
rests and quantized musical waits separately from processing delays.

**6F-4 measurements complete, profiles unqualified (2026-12-16).** The [recorded Chromium trials](../docs/performance/2026-12-15-playback-headroom.md#phase-6f-4-correct-decisions-did-not-guarantee-headroom)
matched 9,010 decisions at 48 kHz. Replace passed. Steady p99.9 failed in
five processes, and both restart paths failed p99 in trial 4. No later
score change exceeded a quantum of thread CPU. Keep the elapsed-time failures.
The response trials matched 480 edits per rate. First-render traces matched
28/30 at 48 kHz and 30/30 at 44.1 kHz. Leave the incomplete percentile open.
At [44.1 kHz](../docs/performance/2026-12-15-playback-headroom.md#441-khz-also-missed-steady-headroom-without-edits-2026-12-16)
all 9,010 decisions matched. Steady p99.9 failed in trial 5. A broken trace
in trial 1 leaves the three transition results open. Separate diagnostics
found runnable wait around all seven active overruns, and [no consistent
increase in draft time](../docs/performance/2026-12-15-playback-pressure.md#phase-6f-4-later-drafts-did-not-consistently-take-longer-2026-12-16).
Retain the failures. Repeat the complete schedule on the intended playback
host, separate from any diagnostic instrumentation.

**Accepted response targets (2026-12-16).** Use 120 BPM
as a design reference, never as a tempo-dependent runtime rule. Allow one
beat for a cold start, a tenth of a beat to resume an existing graph and
half a beat to adopt an edit. These bound software response, not the time
until the next authored note or output at the speaker.

| Operation | Start → end | Required p95 |
|---|---|---:|
| Play | Click handler → first completed render with the new score | 500 ms |
| Resume | Click handler → first completed render after resuming | 50 ms |
| Automatic edit | Last editor dispatch begins → that version owns future onsets | 250 ms |

Record these targets in each new response plan before capture. Keep earlier
untargeted runs exploratory. For each profile use 30 fresh processes
and nearest rank 29. For edits take the slowest of four per process for
each material and method separately, including draft work and debounce.
Keep medians for diagnosis. A predeclared accepted edit that never arrives
cannot disappear from the roster. Use the trace when uniquely matched,
otherwise retain only independently proven bounds. Two definite excesses
prove failure. A pass needs complete evidence and at most one upper bound
above target. Keep ambiguous cases open. Do not use the [exploratory comparison](../docs/performance/2026-12-15-playback-headroom.md#a-typical-edit-can-hide-a-slow-edit-in-the-same-session)
to retrospectively qualify a build or change the admission rules.

#### Follow-up work outside #570

- Keep the existing 200 ms debounce after draft confirmation. Compare
  overlapping the quiet interval with draft work only if pursuing edit
  latency. Check intermediate submissions as well as response time.
- Measure cold startup separately from steady scheduling delays. Keep
  worklet CPU, elapsed time and runnable wait separate. Apply the accepted
  targets only to a new, predeclared campaign on a named playback host.

#### 6F-5. Verify device output and publish the evidence

**Deferred to device qualification.** The headless checks cover scheduled
onsets and digital output. No hardware loopback has been measured.

Capture the actual output or a calibrated hardware loopback. Compare the
6F-2 markers and waveform with expected timing, accounting for capture latency
and clock drift. Keep output loss separate from attribution to adoption.
Stop on unexplained regressions, unbounded growth or missed deadlines caused
by adoption. Report the build contract and each profile's four verdicts with
reproduction inputs, coverage, measurements, witnesses and unresolved limits.
Without device evidence, retain the headless findings and leave device
continuity inconclusive.

### Verification commands

At each MoonBit step run `NEW_MOON_MOD=0 moon check` and affected package tests.
For shared changes run the full suite. At cutover run the repository boundary
checks in [AGENTS.md](../AGENTS.md) and the affected CI jobs, including:

```bash
bash specs/score-arena/check.sh
NEW_MOON_MOD=0 moon test
NEW_MOON_MOD=0 moon info && NEW_MOON_MOD=0 moon fmt
NEW_MOON_MOD=0 moon build --target wasm-gc --release
scripts/check-browser-abi.sh
scripts/check-render-allocations.sh
scripts/check-native-render-allocations.py
NEW_MOON_MOD=0 npm run test:browser
npm --prefix web/live run build
npm --prefix web/live test
```
