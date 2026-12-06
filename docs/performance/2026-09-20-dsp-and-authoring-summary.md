# DSP and Authoring — Consolidated Findings

DSP and external-authoring performance work, 2026-04 through 2026-12.
Original sources at
[`docs/performance/` at commit 5a8e495](https://github.com/dowdiness/moondsp/tree/5a8e495e5ba3524ebe856643fd0526eff3440430/docs/performance).
Targets and toolchains differ by experiment; the comparisons below retain
their recorded scope. Repetitive per-build suite tables are omitted;
in-tree benchmarks serve regression detection.

## sine-allocation

*Source: 2026-09-14 Wasm-GC sine allocation fix. Base: `0979c8e`.*

Wasm-GC oscillator's private sine kernel replaced its two-element scratch
`Array` with scalar locals. Core coefficients, reduction cutoffs,
cancellation corrections, evaluation order retained. Other targets use
`core.math.sin`; public `.mbti` unchanged.

**Regression tests:** 65 537 phases, exact `Double` bit patterns vs
`core.math.sin` (signed zero, subnormals, quadrant boundaries, cancellation,
wrap-to-one, overflow). **Browser PCM:** Original vs fixed WASM rendered
4,718,592 samples across nine graphs, zero mismatches (`Object.is` including
signed zero). **Allocation:** WAT shows no heap/reference ops in sine call
graph. Sampling harness: ~92 MB → ~0.23 MB (1 graph), ~1470 MB → ~0.39 MB
(16 graphs). Residual includes harness; not zero-allocation claim.
**AudioWorklet:** Paired browser traces (~15 s/variant). Original: 430 minor
GC events. Fixed: 0. One fixed window recorded one underrun (11.625 ms) with
zero GC; original recorded none. **Does not establish glitch-free audio.**

## pan-allocation

*Source: 2026-11-30 issue #254 pan follow-up. Base: `0cba25c`. Lead from the
investigation note in #287 by @e780671166-netizen.*

`pan_left_gain` / `pan_right_gain` called `@math.cos` / `@math.sin`. On
wasm-gc, core's `sin` and `cos` build `let y = [0.0, 0.0]` on every call, even on
the small-angle path that never reads it. `Pan::process` and the feedback
graph compute both gains once per block per Pan node, so each Pan node made
4 GC constructions per block (1,500/s at 48 kHz / 128). The fix calls
`@trig.cos` / `@trig.sin`, the scalar kernels the oscillator and biquad
already use; the pan angle, [0, π/2], is inside their range.

**Method:** moonc `v0.10.21+06da1ed44`, `--target wasm-gc --release`,
Binaryen 125, Node 26.13.1 with `--experimental-wasm-custom-descriptors`
(audit artifact only). A probe compiled oscillator → pan → stereo output as a
`StereoDsp` and rendered N blocks; `scripts/instrument-wasm-allocations.py`
counted executed `struct.new*` / `array.new*` per function.

| Blocks | Constructions before | After |
|---:|---:|---:|
| 1,000 | 4,176 | 172 |
| 2,000 | 8,176 | 172 |

Before, the only counts that grew with N were the two gain functions, 2 each
per call (an array and its wrapper). After, all 172 are setup. The probe's
printed sample sum was identical before and after, and a scratch test found
`pan_left_gain` / `pan_right_gain` bit-identical to core over 200,001 positions
on wasm-gc, js, and native. Probe wasm SHA-256: before `31396aeb629f9b2a…`,
after `3ee7771ff89855bc…`. No AudioWorklet trace was taken: the removed
stream is 1/128 of the per-sample sine case above, and counts alone do not
show audible effect.

```sh
NEW_MOON_MOD=0 moon build --target wasm-gc --release   # with the probe package below
moon-wasm-opt --all-features -S probe.wasm -o probe.wat
python3 scripts/instrument-wasm-allocations.py probe.wat counted.wat
moon-wasm-opt --all-features counted.wat -o counted.wasm
# instantiate with spectest.print_char and moonbit:ffi.make_closure, call _start,
# then sum the exported alloc:* globals
```

```moonbit
// moon.pkg: import dsp and graph; pkgtype(kind: "executable")
fn main {
  let context = @dsp.DspContext(sample_rate=48000.0, block_size=128)
  let graph = @graph.AnalyzedGraph::analyze([
    @graph.DspNode::oscillator(@dsp.Waveform::Sine, 220.0),
    @graph.DspNode::pan(0, 0.3),
    @graph.DspNode::stereo_output(1),
  ])
  guard @graph.StereoDsp::compile(graph, context) is Some(dsp) else { abort("") }
  let left = @dsp.AudioBuffer::filled(128)
  let right = @dsp.AudioBuffer::filled(128)
  let mut sum = 0.0
  for _ in 0..<1000 {
    dsp.process(context, left, right)
    sum = sum + left.get(0) + right.get(127)
  }
  println(sum)
}
```

**Hot-swap crossfade, same cause.** `equal_power_old_gain` /
`equal_power_new_gain` in `graph/internal/staging` called `@math.cos` /
`@math.sin` once per **sample** while a crossfade runs, 4 constructions per
sample. They now call `@trig` too (progress ∈ [0, 1], angle ∈ [0, π/2]), and
staging may import `trig`. A probe that swaps one `Dsp` (sine → output) for
another with a 4,800-sample crossfade and renders 39 blocks: 19,754
constructions before (9,728 in each gain function), 294 after, none growing
with the fade. Same printed sum; gains bit-identical to core over 200,001
progress values on wasm-gc, js, and native. Probe wasm SHA-256: before
`9dd58b2eeea3e98b…`, after `c639418836652bab…`. The probe is the pan one with
`DspHotSwap::from_graph(a, crossfade_samples=4800)`, `queue_swap(b)`, and
`process` in the loop.

The probe module imports functions, so the instrumenter now inserts its
counters after the last import (Wasm text rejects definitions before an
import); the browser module has no imports and instruments byte-identically.

## phase-step-allocation

*Source: 2026-12-02 issue #354. Base: `607e08b`. Regression from #320
(`5ade8f2`); `e75a432` is its parent.*

GC constructions counted by `scripts/check-render-allocations.sh`, which
fails when they grow with N. moonc `v0.10.21+06da1ed44`,
`--target wasm-gc --release`, Binaryen 125, Node 26.13.1. Before is the fix's
source files reverted to `607e08b`; the probes are the same.

| Probe (`scripts/render_allocations`) | N | Before, N | Before, 2N | After, N and 2N |
|---|---:|---:|---:|---:|
| `render_every_node_kind` | 1,000 blocks | 134,749 | 268,749 | 749 |
| `render_feedback` | 1,000 blocks | 256,189 | 512,189 | 189 |
| `render_hot_swap` | 1,000 blocks | 4,283 | 8,283 | 283 |
| `tick_demo` | 128,000 calls | 230,431 | 460,831 | 26 |

The issue's own probe (oscillator → biquad → pan and `oscillator_from`) made
322 constructions at `e75a432`, 130,324 / 260,324 at `607e08b`, and 324 / 324
after the fix, at 1,000 / 2,000 blocks. No AudioWorklet trace was taken.

## phase-modulation

*Source: 2026-12-04 issue #328. Base: `9116413`.*

`moon bench -p dowdiness/moondsp/graph --target wasm-gc --release`, moonc
`v0.10.21+06da1ed44`, shared orb, base and change run alternately, two runs
each (µs, mean of 10 batches). `bench/process/phase_modulation` compares two
seven-node two-operator graphs that differ only in whether the carrier reads
the scaled modulator as its phase offset.

| Shape | 64 | 128 | 256 |
|---|---:|---:|---:|
| two operators, unmodulated | 2.65–2.67 | 5.18–5.22 | 10.19–10.35 |
| two operators, modulated | 3.01–3.10 | 5.83 | 11.39–11.49 |
| one operator modulating itself (feedback, per sample) | 3.74–4.04 | 7.47–7.74 | 15.18–15.23 |

The phase input costs about 0.6 µs per 128-sample block, about 5 ns a
sample: the offset read, the wrap and the finiteness check. A first version
checked finiteness on every frequency-signal oscillator and slowed
`minimal_voice` from 2.46–2.48 to 2.76 µs at 256; with the check only on the
phase path, `minimal_voice` (2.49–2.51 against base 2.47–2.52 µs) and
`fm_voice` match base.

## graph-control

*Source: 2026-09-20 graph single-control allocation probe. Base: `e2c3fd7`.*

`Dsp::apply_control` / `StereoDsp::apply_control` constructed one-element
batches via `apply_controls_impl`. Fix routes directly to
`CompiledGraph::apply_control_impl`. Validation/transactional semantics
unchanged. **Method:** Native release, GNU linker wrappers counting
`malloc`/`calloc`/`realloc`/`mi_malloc` during measured loops. 3-node mono
and 4-node stereo, same prebuilt gain control × 1 000. **Result (allocations
per 1 000 calls):** mono `apply_control` 7 000 → 4 000, stereo `apply_control`
7 000 → 4 000, retained-batch `apply_controls` 7 000 → 7 000. PCM matched at
index 32. **Limits:** Counts allocation *calls*, not bytes/time/GC/glitches.
`Result`-returning API still allocates (4 calls/update). **Not an
allocation-free control API claim.**

## constant-fold-barriers

*Source: 2026-07-19 runtime-control constant-fold barriers. Base: `fcc167f` plus the working-tree correction; Moon 0.1.20260713.*

Optimizer retains runtime control nodes (`Gain`, `Clip`) during constant
folding so controls/bindings keep targeting the authored parameter kind.
Pure arithmetic still folds beneath those nodes. **Isolated A/B (128
samples):** Folded `Constant(5) → Output` 0.856 µs; retained
`→ Gain(0.5) → Output` 1.28 µs (+0.424 µs); retained `→ Clip(5) → Output`
1.27 µs (+0.414 µs). Absolute cost ~0.41–0.42 µs per affected render
(~0.016 % of 2.667 ms block budget). Large relative % because folded
baseline is the two-node floor. Quantifies exact structural difference;
does not attribute whole-engine drift. Exploratory follow-up in
[`control-aware-partial-evaluation.md`](../control-aware-partial-evaluation.md).
The original records `moon bench` without an explicit target. These local
benchmark numbers are not verified AudioWorklet callback timings.

## delayline-reset

*Source: 2026-09-19 DelayLine valid-range reset. Physical-fill baseline: `c627749`.*

`DelayLine::reset` no longer zero-fills its circular buffer — constant-time
valid-range clear. Unwritten samples read as silence; delay/feedback
unchanged. Voice prepared-slot steals use the same `reset()` via
`CompiledDsp::reset_runtime_state`. `StereoReverb` keeps physical zero-fill.
**Focused A/B (wasm-gc, same archive, only `dsp/delay.mbt` differs):**
Reset-only at capacity 480 000: 5.28 ns (valid-range) vs 46.03 µs (physical
fill). At capacity 4 800: 5.23 ns vs 350.83 ns. Reset + 16 ticks at 480 000:
63.80 ns vs 46.29 µs. Warmed steady-state 16 ticks differed by about 15 ns
between variants (58–67 ns vs 52–71 ns), within run-to-run noise.

## shared-reverb

*Source: 2026-09-11 shared stereo room reverb benchmarks.*

Room processed once per playback block, independent of voice count. 128
frames at 48 kHz: wasm-gc 26.05 µs (0.98 % of 2.667 ms quantum), js 23.71 µs
(0.89 %), native 19.58 µs (0.73 %). Local focused snapshot, not a worst-case
AudioWorklet guarantee.

## param-ramp

*Source: 2026-12-06, #450. moon 0.1.20261117, moonc v0.10.21, x86-64 Linux
(WSL2), release builds; shared-workstation timings.*

On RP2350, a `ParamSmoother` gliding pitch after most strikes raised Sapling
STRIKE's worst block from 2,765 µs to 3,547 µs, because a glide runs until
rounding ends it. `ParamRamp` lands after a fixed whole number of samples and
then rests. `dsp/ramp_benchmark.mbt` times 4096 ticks of a `PhaseStep` at
48 kHz, resting (3 ms length) and moving from 110 to 880 Hz (1 s length, so
the ramp moves for every tick):

```sh
NEW_MOON_MOD=0 moon bench --target native dsp/ramp_benchmark.mbt
NEW_MOON_MOD=0 moon bench --target wasm-gc dsp/ramp_benchmark.mbt
```

| 4096 ticks, three runs | native | wasm-gc |
|---|---|---|
| `ParamRamp` resting | 27.49 / 28.20 / 27.44 µs | 32.11 / 33.14 / 32.61 µs |
| `ParamSmoother` resting | 28.57 / 29.22 / 29.27 µs | 32.66 / 33.06 / 33.01 µs |
| `ParamRamp` moving | 31.42 / 31.80 / 33.53 µs | 43.53 / 42.52 / 44.16 µs |
| `ParamSmoother` moving | 34.11 / 33.80 / 34.96 µs | 43.68 / 42.45 / 43.15 µs |

Resting, both do one load and one comparison and return the current value
(checked in the generated C). The native difference changes sign between
builds: an earlier build of the same code measured the ramp 2–3 % slower in
5 of 6 runs, in either benchmark order. Moving, the ramp converts its count to a `Double` and
divides once per tick, which the host absorbs. **Not measured:** RP2350,
whose Cortex-M33 FPU is single-precision; the STRIKE block cost with
`ParamRamp` needs a board run.

## node-runtime-dispatch

*Source: 2026-12-02 per-node runtime state. Base: `016b8a2`. moonc
v0.10.21+06da1ed44, moon 0.1.20261117.*

A compiled graph holds one `NodeRuntime` per node, each stateful variant
carrying its state, in place of ten parallel `FixedArray[T?]` state arrays.
Process loops dispatch on the runtime instead of the node kind.
**Method:** `NEW_MOON_MOD=0 moon bench -p dowdiness/moondsp/graph -f
graph_benchmark.mbt --target {wasm-gc,native}`, base and new trees run in
alternation for two rounds on a shared workstation. The table compares the
better run of each, at 128-sample blocks. Each hot-swap row queues a swap
and processes one crossfaded block, running two graphs. Block processing of
those four graphs alone was not extracted from this run:

| Case | wasm-gc base → new | native base → new |
|---|---|---|
| process/feedback_voice | 5.43 → 6.08 µs (+12.0 %) | 5.80 → 6.38 µs (+10.0 %) |
| hotswap/minimal_voice | 6.12 → 6.42 µs (+4.9 %) | 5.61 → 5.78 µs (+3.0 %) |
| hotswap/fm_voice | 9.81 → 9.68 µs (−1.3 %) | 9.78 → 9.78 µs (0.0 %) |
| hotswap/full_voice | 13.56 → 13.05 µs (−3.8 %) | 13.06 → 13.14 µs (+0.6 %) |
| hotswap/stereo_chain | 15.73 → 15.71 µs (−0.1 %) | 14.70 → 14.24 µs (−3.1 %) |
| topology/replace_node/128 | 20.39 → 19.39 µs (−4.9 %) | 19.47 → 18.19 µs (−6.6 %) |
| topology/insert_delete_roundtrip/128 | 39.08 → 38.31 µs (−2.0 %) | 39.52 → 37.02 µs (−6.3 %) |

The feedback loop dispatches per node per sample. It now loads every node's
runtime object, including stateless nodes (`Gain`, `Mix`, `Output`) that
formerly dispatched on the node's kind field alone. In the generated native
C this adds one dependent load and a reference-count increment per node per
sample. Spread over the benchmark's four stateless nodes, the difference is
about 1.1 ns (native) and 1.3 ns (wasm-gc) per node per sample, derived from
the totals rather than measured directly. Block-at-a-time paths pay it once
per node per block.
It was accepted as the cost of a graph that cannot lack a node's state; the
rejected alternative dispatched on the kind in the feedback loop and kept an
abort for a mismatched runtime. No audio-thread allocation was added.

*Follow-up 2026-12-02 (#349 step 1). Base: `bf324e0`.* Each compiled node now
holds its parameters, input buffers and state in one value, and control
batches are checked before they are applied, with no staged copy of the
graph. Same method; better of two alternating runs, 128-sample blocks:

| Case | wasm-gc base → new | native base → new |
|---|---|---|
| process/feedback_voice | 5.77 → 5.57 µs (−3.5 %) | 6.32 → 5.79 µs (−8.4 %) |
| process/minimal_voice | 1.64 → 1.63 µs (−0.6 %) | 1.66 → 1.62 µs (−2.4 %) |
| process/fm_voice | 6.31 → 6.24 µs (−1.1 %) | 6.27 → 6.18 µs (−1.4 %) |
| process/full_voice | 4.85 → 4.93 µs (+1.6 %) | 4.96 → 4.86 µs (−2.0 %) |
| process/stereo_chain | 9.41 → 9.36 µs (−0.5 %) | 8.91 → 8.77 µs (−1.6 %) |
| hotswap/full_voice | 12.96 → 12.72 µs (−1.9 %) | 12.89 → 12.79 µs (−0.8 %) |
| hotswap/stereo_chain | 15.89 → 15.42 µs (−3.0 %) | 14.60 → 14.53 µs (−0.5 %) |
| compile/full_voice | 9.33 → 8.73 µs (−6.4 %) | 6.29 → 5.89 µs (−6.4 %) |
| compile/stereo_chain | 13.97 → 13.27 µs (−5.0 %) | 8.52 → 7.88 µs (−7.5 %) |

The feedback loop loads one object per stateless node again. Block
processing of the other graphs changes by less than the run-to-run spread.
Compile no longer clones every node twice or builds a control scratch copy.

## external-authoring

*Sources: 2026-06-02 external authoring, 2026-06-03 cross-target / diagnostic
/ realistic snapshots.*

External graph-authoring/control measured in isolation across wasm-gc,
native, and JS. Fixtures: synthetic mono chains (10/34/130 nodes), realistic
shapes (branch fan-out, mix bus, terminal stereo, feedback loop), and
diagnostic/rejection paths. **Measured peaks:** Largest authoring operation
in these snapshots: 130-node template compile — wasm-gc 55.74–63.35 µs, native
~48 µs, JS ~130 µs. All below 60 Hz UI frame (16.6 ms) in these fixtures.
Block-boundary control application peaked at ~17.56 µs (native, synthetic
large topology-controller path) — below 2.667 ms audio budget in this
fixture. **Separation enforced:** template analysis, binding generation,
string-key resolution, topology edits, compile, and hot-swap setup stay off
the audio callback. Audio consumes only prepared state: precompiled graphs,
validated bindings, pre-resolved `GraphControl`. **Cross-target:** wasm-gc
is the AudioWorklet baseline; native for future plugin experiments; JS
practical with Node-specific caveats.

## Historical baselines

*Sources: 2026-04-01 baseline + after-dedup, 2026-04-09 pre-redesign,
2026-05-10 post-redesign, 2026-06-10 core-method adoption, 2026-06-10
declarative loop sweep.*

Older architecture/style-refactor tables are omitted: cross-run suite
numbers are not a controlled comparison against the current engine.
The 2026-05-19 voice-template investigation found `validate_voice_template`
compiled and discarded a graph (waste-to-productive ratio 0.89×–1.06× on
wasm-gc/native), costing 1.6–7 µs of control-thread work per call. It deferred
the change until an authoring-latency complaint, sustained rates above
1 kHz, or JS-target evidence justified it. This is a historical tradeoff,
not a prohibition on future optimization.
