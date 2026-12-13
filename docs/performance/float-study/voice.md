# The voice hot path in Float: prototypes, errors, generated code and board times (2026-12-11)

> Stage C4 deleted the prototypes once `dsp` held every part (ADR-0044). This record describes them as they were at [`f4379f99`](https://github.com/dowdiness/moondsp/tree/f4379f99cb3852735507d6803bc05166ddee562a), and its links to code point there; the scripts and probes of this checkout measure `dsp`'s parts instead ([voice-dsp.md](voice-dsp.md), 2026-12-13).

Issue [#458](https://github.com/dowdiness/moondsp/issues/458), stages A and B. The candidates live in [`proto/float_voice`](https://github.com/dowdiness/moondsp/tree/f4379f99cb3852735507d6803bc05166ddee562a/proto/float_voice), which imports no moondsp package; the comparison variants and a STRIKE-shaped workload live beside them in [`proto/float_voice/study`](https://github.com/dowdiness/moondsp/tree/f4379f99cb3852735507d6803bc05166ddee562a/proto/float_voice/study). `dsp` is unchanged and remains the Double baseline. Decisions: [ADR-0044](../../decisions/0044-voice-hot-path-numerics.md). Inventory of every production `Double`/`Float` use: [inventory.md](inventory.md).

**Result.** The candidates are a Q0.32 phase and step, a `Float` minimax sine, ramps and envelope stages built on one counted segment, and a Q0.32 glide that carries its fraction. They meet every criterion below but one: the composite voice misses its −80 dBFS criterion with STRIKE's stage lengths (−53.1 dBFS), from stage timing, not precision; it passes only with lengths `Adsr` reaches exactly, a restriction added after the first run ([corrections](#criteria-fixed-before-comparing)). They allocate nothing; their per-sample code on Cortex-M33 calls no software double routine, and a strike or gate no longer needs `Double` either; only preparing a value from Hz or seconds does. Three binary32 variants fail their criteria and are recorded as counterexamples: a binary32 phase, an accumulated `Float` envelope and `dsp`'s per-tick ramp division in `Float`.

On the Pico 2 H (RP2350, 150 MHz), a STRIKE-shaped voice built from the candidates takes **2.118 µs per voice-sample in its slowest block from SRAM and 2.236 µs from flash**, struck every block. That **fails Sapling's 2.0 µs gate** by 5.9 % and 11.8 %. STRIKE's Double voice, measured in the same firmware image, takes 24.63 µs and 24.93 µs: the candidates are 11.6 and 11.2 times faster. Every timed prototype part allocates nothing. Precision is no longer the bottleneck: fixed per-sample work is (see [Board measurements](#board-measurements) and [Board estimate](#board-estimate)).

## Baselines and tools

| Item | Revision |
|---|---|
| moondsp | main `3d8386a`; the hot-path arithmetic of `osc.mbt`, `ramp.mbt`, `env.mbt` and `smooth.mbt` is identical at Sapling's pinned `92fd331` (only renames differ) |
| Sapling | board runs of this study: `38ac873` (`perf/strike-dsp-bench`) with the parts below; the 2.0 µs gate from `1d61b1d` ([report](https://github.com/dowdiness/sapling/blob/1d61b1d1cb988a43f89de592fd87f4da5dfd8aff/docs/hardware-validation/pico2h-2026-12-11-dsp-bench-float-strike.md)) |
| Board | Pico 2 H, RP2350 at 150 MHz; Pico SDK 2.1.1, picotool 2.1.1, `-DPICO_BOARD=pico2 -DCMAKE_BUILD_TYPE=Release` |
| MoonBit | moon `0.1.20261126 (ccd306a)`, moonc `v1.0.0-rc1+3c0520448` (Sapling's board builds used rc2) |
| Arm | arm-none-eabi-gcc 13.2.1, `-mcpu=cortex-m33 -mthumb -mfloat-abi=softfp -mfpu=fpv5-sp-d16 -O3 -fwrapv -fno-strict-aliasing -ffp-contract=off` |
| Host | Linux x86-64 (WSL2), Node v24.14.1 |

## The candidates

| Part | Representation | Per tick |
|---|---|---|
| `StepQ32`, `OscQ32` | phase `UInt` turns over 2³²; step two's-complement `Int`. Both conversions (`Double` at preparation, `Float` on the audio path, and the PM offset) truncate toward zero modulo 2³² by one rule | one integer add; wrapping folds, negates and drops whole turns. `tick_sine` reads at the phase and `tick_sine_offset` at the phase plus a converted offset: the caller picks one, nothing tests the offset for 0 |
| `sine_of_q32` | phase folded to a quarter turn in integers, one Int→Float conversion, degree-9 odd minimax polynomial in `Float` | 11 `Float` operations (10 in the polynomial) |
| `Segment` (private), `Ramp` | `end − left·step`: counted down to the end, so nothing accumulates, the last tick is the end exactly, and no value passes it | one conversion, one multiply, one subtraction; one comparison at rest; before its first tick it reads its start exactly |
| `Envelope` | each stage a segment from the present level to the stage's end; lengths are whole `Ticks`, sustain a checked `SustainLevel`; a stage with nothing to cover takes no tick; the level is the segment's present value, which gates and copies start from | one segment tick; a stage's last tick starts the next (two `Float` divisions, a `ceil` and a checked `Float::to_int`) |
| `OneShot` | an attack–decay envelope for a struck sound: a strike rises to 1 and falls to 0, a strike at the peak falls from 1 at once, then the envelope is idle, its only silent state; no gate, sustain or release | as `Envelope`; the cold stage start is kept out of line (`#inline(never)`) |
| `StepSmoother` | the exact current step as an `Int`; each tick moves by `share · distance` truncated to whole units and carries the fraction | one multiply-add, three Int↔Float conversions and a few integer and `Float` comparisons (56 instructions on M33 without inlining) |
| `SampleRate`, `Ticks`, `Smoothing`, `SustainLevel` | checked once when made, a bad value refused with a typed `InvalidSetting`; nothing that takes one checks it again. Durations and smoothing times take a `SampleRate`, not a rate to check. `Ticks` is `Instant` or `Over(n)` with `n ≥ 1`, a read-only enum only `of_seconds` and `of_count` make, so a stage or ramp matches on it instead of testing a length for zero. `Smoothing` takes shares from 2⁻²⁴ (about 349.5 s at 48 kHz) to 1, so a glide's carry always grows; a carry stalls only below 2⁻²⁵ (about 699 s), so the bound is conservative | — |

## Criteria fixed before comparing

| Property | Criterion | Test |
|---|---|---|
| Slow phase | 1 mHz at 48 kHz advances 0.01 ± 1e-4 turn in 10 s, changing on every sample, both directions | `phase_test.mbt` |
| Frequency | 20 Hz–18 kHz (1/3 octave, ±) within 0.1 cent over 1 s | `phase_test.mbt` |
| Sine kernel | ≤ 3e-7 (5 ulp at 1) for Float kernels, ≤ 5e-8 for the candidate polynomial evaluated in Double, around 0, ¼, ½, ¾, 1 turn and a sweep | `phase_test.mbt`, `study/oscillators_test.mbt` |
| Distortion | waveform error against `sin` of the oscillator's own phase ≤ −100 dBc over 0.1 s at 20 Hz, 997 Hz, 18 kHz | `phase_test.mbt`, `study/oscillators_test.mbt` |
| Phase modulation | read at phase + offset mod 1 within 3e-7 (Q0.32), 1e-7 (Double poly) or 5e-7 (binary32) for offsets from 1e-9 to 3e9 turns; a non-finite offset makes only that sample NaN | `phase_test.mbt`, `study/oscillators_test.mbt` |
| Ramp | lands on tick N exactly, monotone, between start and target, also after retargeting; ≤ 1e-6 from the line for a normalized 10⁶-tick ramp | `ramp_test.mbt` |
| Envelope | a whole stage takes its length and ends on its exact level, `Adsr` within one tick; monotone; zero-length stages pass in the same tick; ≤ 1e-6 from the line | `envelope_test.mbt`, `one_shot_test.mbt` |
| Glide | ends on its target, monotone, within 0.1 cent of `ParamSmoother[PhaseStep]` (pinned as `StepSmootherDouble` since stage C2) or 0.02 Hz near 0 Hz; the last jump at most one unit at 20 ms, 1 s and 10 s; no stall at the slowest accepted share; time constant within 1 % at 20 ms, 1 s, 10 s | `smooth_test.mbt` |
| Voice | within 1e-4 (−80 dBFS) of a Double mirror for 10 ms after a strike from silence; Q0.32 truncates a frequency by up to 11.2 µHz at 48 kHz, so only short windows are compared sample by sample. **Fails** with STRIKE's lengths; held with lengths `Adsr` reaches exactly | `study/voice_test.mbt` |

Where a criterion is a law rather than a measurement, the tests state it as a quickcheck property over random settings and random sequences of gates, parameter changes, copies, strikes and ticks: an envelope's or one-shot's level stays consistent with its stage and each stage moves toward its end within its length; reconfiguring or copying with the same settings keeps the stage and level, on lines up to 2³⁰ ticks; a stage changed partway reaches its end in `Adsr`'s count of ticks, within two and the ticks the gap between them before the change is worth at the new rate (a first version without that gap held only for quickcheck's default seed); a stage changed partway takes `⌈share · length⌉` ticks, checked in integers at levels k/2ⁿ, where every value involved is exact in binary32; a ramp's retarget starts from its present value; a voice renders the same samples in any blocks; every setting is accepted exactly in its domain. Every property was checked by putting a defect back and seeing it fail: among them a decay to sustain 1 that rose, a guard that skipped long releases, a stage restarted whole, a strike at the peak that stayed put, a ramp that restarted on its own target, a negative depth share accepted, the depth stage read after its tick, silence decided by the idle stage, an extra tick in `render`, a reset or copy one unit off, a sample rate of 0 accepted, durations rounded instead of rounded up, a sustain level of 1 refused, a smoothing share below 2⁻²⁴ accepted, an infinite phase step accepted, a release at the wrong share and a strike from 0 instead of the present level. Each property labels the cases that matter (a stage changed partway, sustain raised to 1 during a decay, a line of 2²⁴ ticks, two strikes at once, each setting out of its domain), and the test output gives how often each occurred; generators mix their bits, as quickcheck draws mostly small numbers. Fixed inputs remain for measurements and for worked examples of a contract. Not covered by any property: whether a restrike glides or jumps while the voice still rings (only the recorded windows show it).

Criteria changed after a first run, each for the stated reason:

- The Double-ramp comparison scales its 1e-9 tolerance by the values' magnitude as well as the span, because both implementations round relative to the values. After the second review it also drives both ramps through retargets mid-ramp, resets and zero-length ramps, not only one target from rest.
- The ramp's bound against `dsp`'s ramp was four binary32 steps of its values' magnitude. It held only for quickcheck's fixed seed: a 3,867-tick ramp from 549.712 to −490.6 is 5.19 steps off, now a counterexample test. `end − left·step` rounds four times, up to 7 steps, so the bound is now 8.
- The glide's share floor of 2⁻²⁴ was added after a 700 s glide stalled one unit short of its target. Its stated reason was wrong: a carry stalls only below 2⁻²⁵ (about 699 s), so the floor is conservative, not exact.
- The glide's 0.1 cent tolerance was 5.8e-5, slightly above 0.1 cent (5.776e-5); it is now 5.777e-5, tighter, and still holds.
- The voice criterion is held only after strikes from silence, and only with stage lengths `Adsr` reaches exactly (powers of two in samples, with the hits' decays set to match). With STRIKE's lengths it fails, −53.1 dBFS, and that failure is recorded as a counterexample test ([Composite voice](#composite-voice)).
- The Double polynomial's bound was 4e-9, the error of the unrounded Remez fit. The variant evaluated that unrounded polynomial, not the candidate's. It now evaluates the candidate's binary32 coefficients exactly, whose error is 4.93e-8, so the bound is 5e-8.
- The ramp's line test used 2²⁰ ticks, where every value is exact in binary32 and an accumulating ramp passes too. It now uses 10⁶ ticks, where an accumulating ramp is 9.5e-3 off.

One candidate failed its glide criterion and was redesigned rather than given a looser bound. It kept the remaining distance as a `Float`, which loses up to 2⁻²⁵ of it on every tick, 0.027 Hz near 0 Hz.

## Results

### Phase and PhaseStep

| Phase | 1 mHz in 10 s (start 0.5) | Worst error, 20 Hz–18 kHz | Waveform error at 20 Hz / 997 Hz / 18 kHz | Board, SRAM (µs per sine) |
|---|---:|---:|---:|---:|
| `Double` (`dsp`, core `sin`) | 0.0100000 | 8.1e-11 cent | −153.3 / −153.7 / −158.3 dBc | 2.385 (`osc_sine`) |
| `Double`, the candidate polynomial in `Double` | 0.0100000 | 8.1e-11 cent | −147.9 / −147.5 / −147.2 dBc | 2.920 (`fv_osc_double_poly`) |
| `Double`, folded, then narrowed into the `Float` polynomial | 0.0100000 | 8.1e-11 cent | −145.1 / −145.1 / −147.2 dBc | 1.288 (`fv_osc_double_narrow`) |
| binary32 | **0 (stalls)** | 0.060 cent at 20 Hz | −145.4 / −145.4 / −147.2 dBc | 0.392 (`fv_osc_float`) |
| **Q0.32** | 0.0099465 | 6.8e-4 cent | −145.2 / −145.1 / −147.2 dBc | 0.273 (`fv_osc_q32`) |

The board column is one SRAM firmware image: `osc_sine` is `dsp`'s own `Oscillator` timed by Sapling, the same phase code and narrowing as `fv_osc_double_poly` with core `sin`; the others are this study's variants. Sapling's leaner Double oscillator with the Pico SDK `sin`, `osc_d_trig`, takes 1.880. Q0.32 meets every criterion. Its grid is `sr / 2³²` (11.2 µHz at 48 kHz) and conversion truncates, so a step plays at most one unit slow. A step under one unit is zero, so it cannot play frequencies under 11.2 µHz at 48 kHz; a `Double` phase at 0.5 turn plays down to about 2.7 pHz. The binary32 phase fails the slow-phase criterion (counterexample). The audio-path `Float` conversion gives the same units as the prepared `Double` one on every binary32 quickcheck sampled. A non-finite audio-path step is a zero step, so the phase holds, as a graph oscillator's does at a non-finite frequency.

### Sine kernel

`sine_quarter` is a degree-9 odd minimax polynomial for `sin(2πu)`, `u` in [−¼, ¼]. The Remez fit's error is 3.34e-9; rounded to binary32, its coefficients give 4.93e-8 in exact arithmetic. Measured once over every input, its error against `sin` is at most 2.06e-7 over every binary32 `u` in [0, ¼] (`sine_quarter`) and 2.07e-7 over every Q0.32 phase of a quarter turn (`sine_of_q32`); the tests hold 3e-7 over a 2⁻¹⁶ sweep and every fold boundary. Zeros at 0 and ½ turn are exact. It does not divide, reduce a range, call a library or allocate on any backend, unlike core `@math.sinf`, which allocates on every call on the board (3.0 µs) and is not used.

### Ramp

| Ramp | Tick when moving | Normalized long ramp, worst distance from line |
|---|---|---:|
| `dsp` `ParamRamp` (`Double`) | 2 Int→Double, 1 Double division, `toward` (2 `is_finite`, 4 range comparisons) | not measured at this length |
| `study` `RampDouble`: the countdown in `Double` | 1 conversion, 1 multiply, 1 subtraction | within 1e-9 of `dsp`'s values, relative to the spans and values (0 to 4,800 ticks, through retargets and resets) |
| **`Ramp`** (a segment) | the same in binary32 | ≤ 1e-6 over 10⁶ ticks |
| `dsp`'s per-tick division in `Float` (test only) | — | **4.5e-4** over 2²⁰ ticks; a 2²⁵-tick ramp does not move on its first tick, because 2²⁵−1 has no binary32 value and rounds to 2²⁵, so the kept share is 1; above 2²⁴ every tick whose `left + 1` rounds down to `left` stalls |

`Ramp` lands exactly, stays monotone and between its ends after retargeting (quickcheck over 1 to 2²⁰ ticks), and tracks `dsp`'s ramp within eight binary32 steps of its values' magnitude (four, the first bound, fails: [corrections](#criteria-fixed-before-comparing)). The bound holds while 1/N exceeds about three binary32 rounding steps, about 2²² ticks (87 s at 48 kHz); longer ramps were not tested. A span beyond binary32 range has no finite step, so the ramp jumps to its target instead of producing NaN. Before its first tick a ramp reads its start exactly, also near binary32's limit, where `length · step` can round past the largest value. `Ticks` refuses a negative, NaN or endless duration; it takes a `SampleRate`, refused once when made unless positive and finite.

### Envelope

| Envelope | Per-tick work | 60 s decay at 32 kHz (1,920,000 exact) |
|---|---|---:|
| `dsp` `Adsr` | 1 Double division per active tick, accumulated level | 1,920,000 ticks |
| `study` `AdsrDouble`: increments divided on change | accumulated level | identical bits to `Adsr` (quickcheck over random events) |
| `study` `AdsrFloat`: the same in `Float` | accumulated binary32 level | **1,904,915 ticks** (0.79 % early) |
| **`Envelope`** (stages as segments) | one segment tick | 1,920,000 ticks, ends on 0, ≤ 1e-6 from the line |

Each whole stage takes its length in ticks and ends on its exact level. `Adsr` takes the same within one tick, and every level is within the largest stage step of `Adsr`'s (quickcheck). With lengths `Adsr` reaches exactly, the two stay within 1e-6 throughout. `Adsr` sometimes takes one tick more because its accumulated level falls short: a 3 ms attack at 48 kHz, exactly 144 samples, reaches 1 on tick 145.

A stage that restarts partway starts from the present level and takes `⌈share · length⌉` ticks for the share of the stage left to cover, so it keeps its rate within one tick of its length. Examples are a retrigger from a ringing level and a release copied or reconfigured partway; `gate_off` itself releases over the whole length from any level, as `Adsr` does. From 0.125 with a 4-tick attack, the levels are 0.34375, 0.5625, 0.78125, 1 where `Adsr` gives 0.375, 0.625, 0.875, 1. Lengths are whole ticks (`⌈seconds · rate⌉`, as `RampTime`), so a fractional stage length is rounded up. The level an envelope reports, releases from and copies is always the value it is at, the start of its next tick. A stage with nothing to cover takes no tick, also when the stage before it ends: after an attack with a zero-length decay, the attack's last tick plays 1 and the envelope is already at the sustain level, so a release right then starts from sustain, and with sustain 0 the sound stops after the 1. `Adsr` reports 1 in its decay for one more tick and releases from 1 then. A decay never rises: with the sustain level raised to 1 during the decay, by `configure` or a copy, the envelope is at sustain at once, as with a level just below 1. A gate off during the release starts the whole release again from the present level; a gate off while sustaining at 0 is idle at once, where `Adsr` reports a release for one tick. Nothing in a gate, strike or parameter change uses `Double`: lengths and sustain are checked when made, and a stage start costs two `Float` divisions, one `ceil` and one checked `Float::to_int`.

### Glide

`study` `StepSmootherDouble` checks the weight once and drops `Smoothable for PhaseStep`'s per-sample `is_finite` and clamps; every value matched `dsp` bit for bit (quickcheck) before #458 stage C2 made `PhaseStep` Q0.32, and it stays pinned as that comparison. The candidate `StepSmoother` holds the exact current step and moves `share · (target − current) + carry` a tick, truncated to whole units, carrying the fraction. A tick rounds the distance (beyond 2²⁴ units), the product and the sum in binary32; a move at least as long as the binary32 distance takes the target, which also covers a distance that rounds short. The share comes from `−expm1(−1 / (seconds · rate))` and is at least 2⁻²⁴, so a carry in [½, 1) gains at least one binary32 step a tick. A glide over 700 s at 48 kHz stalled one unit short of its target; a carry stalls only below 2⁻²⁵ (about 699 s), so the floor is conservative. The glide ends on its target, stays monotone and within 0.1 cent of `ParamSmoother[PhaseStep]` (or 0.02 Hz near 0 Hz), lands on the first tick at a near-zero time across the full step range (also 2²⁴ + 1 units, which binary32 rounds down), and lands a one-unit glide at the slowest share. Its time constant at 20 ms, 1 s and 10 s is within 1 % (the 10 s one within 5e-7), and at those times its last jump is at most one unit; much shorter times land in fewer, larger moves (at 0 s, one).

### Effects separated

| Change, alone | Error effect | Cost effect on the board (SRAM, µs per call) |
|---|---|---|
| Sine approximation (Double phase, the candidate polynomial in Double vs core `sin`) | waveform error −153.7 → −147.5 dBc at 997 Hz, −158.3 → −147.2 at 18 kHz | 2.385 → 2.920 (`osc_sine`, `dsp`'s oscillator with the same phase code): a Double polynomial in MoonBit is slower than the Pico SDK `sin` |
| Precision of the sine (Double → Float polynomial, Double phase folded first) | −147.5 → −145.1 dBc | 2.920 → 1.288; the fold stays in `Double` |
| Phase representation (Double → Q0.32, Float polynomial) | none in waveform error (−145.1 dBc); frequency error 8e-11 → 6.8e-4 cent | 1.288 → 0.273 |
| Ramp algorithm (per-tick division → countdown), Double | within 1e-9 of `dsp`'s values | no `ParamRamp` part on the board (#450); the countdown takes 0.682 |
| Ramp precision (Double → Float countdown) | ≤ 1e-6 from the line | 0.682 → 0.181 |
| Envelope algorithm (per-tick division → precomputed), Double | none: identical bits | 1.368 → 0.761 (both at 32 kHz); Sapling's baseline also widens each value to `Double` and sums in `Double`, which the variant does not, so part of the difference is the harness (not isolated) |
| Envelope precision (Double → Float, accumulated) | 60 s decay ends 0.79 % early | 0.761 → 0.227 |
| Envelope algorithm (accumulated → segment stages), Float | whole stages exact; `Adsr` within one tick; restarts start from the present level | 0.227 → 0.256 |
| Glide validation (per sample → once), Double | none: identical bits | 3.626 → 1.420; the baseline also scales its target every call (`step_scale` alone: 0.586) |
| Glide representation (Double → exact Q0.32 with carry) | within 0.1 cent; last jump at most one unit at 20 ms to 10 s | 1.420 → 0.507 |

### Composite voice

`study` `HitVoice` has the per-sample work of Sapling's STRIKE voice: six ramps, three one-shot envelopes, two Q0.32 sines with PM, two `Float`-to-Q0.32 step conversions and a `Float` drive curve. After each strike it was compared with a Double mirror built from `dsp`'s `Oscillator`, `ParamRamp`, `Adsr` and `PhaseStep` (`study/mirror_test.mbt`); since stages C1 to C3 changed those, the mirror uses their pinned copies, `study`'s `AdsrDouble`, `OscDouble` and `ParamRampPreC3`. The windows are 10 ms after a strike from silence, a restrike with another tuning while ringing, and a restrike back:

| Stage lengths | From silence | Restruck | Back |
|---|---:|---:|---:|
| Powers of two in samples, which `Adsr` reaches exactly | **−119.5 dBFS** | −34.3 dBFS | −42.4 dBFS |
| STRIKE's 3 ms attack and 35 ms pitch drop | −53.1 dBFS | −38.5 dBFS | −34.1 dBFS |

The criterion **fails** with STRIKE's lengths: −53.1 dBFS after a strike from silence. It passes, −119.5 dBFS, only with lengths `Adsr` reaches exactly, a restriction added after the first run. The STRIKE-length windows measure stage timing, from both sides: `Adsr` accumulates 1/144 per tick of a 3 ms attack and reaches 1 on tick 145, the envelope on tick 144; and 35 ms is 1680.0000000000002 samples in `Double`, which `Ticks` takes as 1681 whole ticks (slope 1/1681) where `Adsr` moves 1/1680.0000000000002 a tick. Restarted from a ringing level, the attack takes `⌈share · length⌉` ticks from it where `Adsr` adds whole-attack steps. Phase modulation turns each into a difference in the carrier. Rendering in blocks of 1, 64 or 256 samples gives identical samples. Silence is a level of 0, as in STRIKE, so a voice struck twice before it plays sounds as the second strike alone from silence, and a depth decay of no ticks plays the same samples as one of a single tick; a review found both broken by earlier changes in this study, and tests now hold them.

## Generated code

[`voice-codegen.py`](https://github.com/dowdiness/moondsp/blob/f4379f99cb3852735507d6803bc05166ddee562a/docs/performance/float-study/voice-codegen.py) builds `scripts/native_render_allocations` (candidates, comparison variants and `dsp`'s voice parts in one program) for Cortex-M33 with `-fno-inline`, so each function keeps its body. It also builds [`scripts/float_study/probe`](https://github.com/dowdiness/moondsp/blob/f4379f99cb3852735507d6803bc05166ddee562a/scripts/float_study/probe/main.mbt) on wasm-gc and JS. From fixed roots (`HitVoice::tick`, `render`, `strike`, `OscQ32::tick_sine`, `tick_sine_offset`, `StepSmoother::tick`, `set_target`, `Ramp::tick`, `set_target`, `Envelope::tick`, `gate_on`, `gate_off`, `OneShot::tick`, `strike`, `StepQ32::from_turns_float`, and the binary32 variants) it follows every call and checks each function reached. On Cortex-M33 a call must go to another reached MoonBit function or to an allowlisted single-precision or runtime helper; on wasm-gc no `f64` operation, conversion or allocation may appear. A missing root fails the check; helpers are covered by following calls from the roots. wasm-gc functions are read as balanced forms, and a reached body that is empty or unbalanced fails. No reached function may call indirectly (`call_ref` or `call_indirect` on wasm-gc, `blx`/`bx` through a register on Cortex-M33). On JS every call must resolve to a reached function or an allowlisted runtime helper, and only allocation patterns are checked, except in the cold bounds trap `$oob`. It passes. Each guard was checked by a mutation after the second review: a Double multiply in `Envelope::enter` fails on Cortex-M33 (`__aeabi_dmul` and both conversions) and wasm-gc (`f64` and promote/demote); a call through a stored closure in `Envelope::enter` fails on all three (`blx` through a register, `call_ref`, an unresolved JS call). Selected Cortex-M33 rows (instructions, relocation lines excluded):

| Function | Instructions | Calls |
|---|---:|---|
| `HitVoice::tick` | 79 | own parts only |
| `OscQ32::tick_sine` or `tick_sine_offset`, + `sine_of_q32` + `sine_quarter` | 5 or 20, + 11 + 19 | `units_of_turns` in `tick_sine_offset` |
| `units_of_turns` (PM offset and audio-path step) | 37 | core `Float::trunc` beyond 128 turns; converts unchecked (see the experiment below) |
| `Float::to_int` (core; left in `StepSmoother` and in stage starts, `ticks_for`) | 21 | none |
| `Segment::tick`; `Ramp::tick`; `Envelope::tick`; `OneShot::tick` | 13; 1; 19; 24 | none per tick; a stage's last tick starts the next |
| `StepSmoother::tick` | 56 | core `Float::to_int`, `Float::trunc` |
| `dsp` `Adsr::tick` | 140 | `__aeabi_ddiv`×3, `__aeabi_dcmple`×7, `__aeabi_dsub`×3, `__aeabi_d2f`×3, … |
| `dsp` `ParamRamp[PhaseStep]::tick` | 41 | `__aeabi_i2d`×2, `__aeabi_ddiv`, `toward` (`is_finite`×2, 9 more double calls) |
| `dsp` `trig::sine_of_turns` | 10 | `__aeabi_dmul`, `__aeabi_dadd`, `sin` |

The `dsp` rows are `dsp` before #458 stage C1. Since C1 `dsp`'s `Adsr` is the counted-segment envelope: `Adsr::tick` is 19 instructions with no double-precision call, and `voice-codegen.py` checks its tick, gates (and since #615 its setters, in place of `configure`) on Cortex-M33 from roots of their own beside the prototypes'. The prototypes' comparisons with the old `Adsr` use its pinned copy, `study`'s `AdsrDouble`. Since stage C2 `dsp`'s `Oscillator` has the Q0.32 phase and `trig`'s `sine_of_q32`, which `voice-codegen.py` also checks from roots of their own; `trig::sine_of_turns` is no longer on its path, and comparisons with the old oscillator use `study`'s `OscDouble`. Since stage C3 `dsp`'s glide is `StepSmoother` and its ramp a `Float` `Ramp` on the envelope's segment, also checked from roots of their own; the generic `ParamRamp[PhaseStep]` of the row above is gone, and comparisons with it use `study`'s `ParamRampPreC3`.

- **Native C**: `float` fields and arithmetic; `-ffp-contract=off` keeps separate `vmul`/`vadd`. The `softfp` ABI moves every `Float` argument and result between core and FPU registers at a non-inlined call.
- **wasm-gc**: only `f32` arithmetic in the reached functions, no `f64` operation, no `f64.promote_f32`/`f32.demote_f64`, no `struct.new`/`array.new`.
- **JS**: each binary32 operation is wrapped in `Math.fround` (15 in `sine_quarter`), with no allocation pattern; JS is not checked for Double arithmetic. The probe printed the same sum, 15789.29, on native, wasm-gc and JS. Every test, including the recorded measurements, passes on native, wasm, wasm-gc and JS: rounding agrees. Performance does not (below).

## Host timings

`moon bench` on the shared host with nothing else running, µs per 256 calls, on the code of this commit: the median of three runs per target, each run the mean of 10 batches. These do not predict a Cortex-M33 without a double-precision FPU. Each part sums its values locally and keeps the sum once per 256 calls: core's `Bench::keep` allocates on every call, and an earlier table that kept every value measured that allocation more than the parts (about 2.5 µs per 256 calls for every cheap part). The Q0.32 PM pair converts its modulator step every sample, as the board part does. The third JS run was slower than both others on every part, Double and candidate alike: by 2–20 % on most, 32–40 % on the four envelope parts.

| Part | native | wasm-gc | JS |
|---|---:|---:|---:|
| sine, `dsp` `Oscillator` | 2.29 | 3.78 | 3.26 |
| sine, Q0.32 | 0.21 | 0.39 | 2.02 |
| sine, binary32 phase | 0.54 | 0.98 | 5.05 |
| PM pair, `dsp` (with `scale` per sample) / Q0.32 (step converted per sample) | 7.08 / 1.95 | 8.49 / 3.42 | 7.84 / 10.99 |
| ramp moving, `dsp` / `Ramp` | 0.89 / 0.21 | 0.94 / 0.23 | 0.93 / 0.60 |
| ADSR decaying, `dsp` / `Envelope` | 0.77 / 0.22 | 1.05 / 0.43 | 0.85 / 0.64 |
| glide, `dsp` / `StepSmoother` | 1.38 / 1.45 | 1.57 / 1.63 | 1.57 / 2.89 |
| voice struck every block, Double mirror / candidates | 12.62 / 5.57 | 21.59 / 10.31 | 25.66 / **35.01** |
| four voices, each rendered into one block (`render`), Double mirror / candidates | 48.95 / 22.34 | 81.03 / 36.70 | 106.09 / **149.65** |
| four voices, each tick summed, Double mirror / candidates | 48.29 / 22.64 | 83.99 / 35.35 | 111.93 / **137.01** |

The Double mirror's `strike` takes tunings and stage times prepared outside the timed loop, as the candidate's does. On JS the candidate voice takes 36 % more time than the Double mirror, because of `Math.fround` and unsigned-integer coercions; the glide and PM pair are slower there too. The browser renders on wasm-gc, where one voice takes 52 % less time (2.1×), four voices through `render` 55 % less (2.2×) and four summed per tick 58 % less (2.4×); the JS backend does not render audio today. On the host the Q0.32 glide is slightly slower than `dsp`'s on native and wasm-gc; on the board it takes 0.507 µs against 1.420 µs for the `Double` glide with its weight checked once ([Board measurements](#board-measurements)).

Four voices through `render` on wasm-gc have moved between 30 and 53 µs across changes that kept their per-tick arithmetic and samples ([Changes since the board run](#changes-since-the-board-run)). The next section traces why.

### wasm-gc: rendering through `render` (2026-12-12)

[`voice-render-gap.py`](https://github.com/dowdiness/moondsp/blob/f4379f99cb3852735507d6803bc05166ddee562a/docs/performance/float-study/voice-render-gap.py) builds [`scripts/float_study/render_gap`](https://github.com/dowdiness/moondsp/blob/f4379f99cb3852735507d6803bc05166ddee562a/scripts/float_study/render_gap/main.mbt), voices exported as wasm-gc functions, and times them under Node (V8, as in Chrome) with and without V8 flags, six rounds in one process. Each variant either calls `render` or ticks the voice in its own loop; the four-voice variants strike with alternating tunings or with one. Steady state (rounds 2–6), µs per block of four voices or of one, on the code of this commit:

| V8 | one voice: `render` / ticked in the caller | four, alternating tunings: `render` / caller | four, one tuning: `render` / caller |
|---|---:|---:|---:|
| default | 12.1–12.4 / 11.7–12.0 | 40.4–42.6 / 34.2–35.2 | 45.9–46.9 / 42.7–43.8 |
| `--no-wasm-inlining` | 16.2–16.7 / 15.9–16.1 | 63.5–65.2 / 64.8–66.6 | 62.8–63.7 / 63.0–65.0 |
| `--wasm-inlining-min-budget=2000` | 5.6–5.9 / 5.5–5.6 | 24.0–24.4 / 21.3–21.5 | 22.6–22.8 / 20.8–21.3 |

In the first round `render` is as fast as the caller's own loop or faster (four voices, alternating: 27.6 against 34.2). It slows down once its caller is recompiled, and `--trace-wasm-inlining`, run on the code before the envelope rebuild, shows why:

- Compiled on its own, `render` has too small a budget to inline `tick`, so it calls a `tick` compiled with all its calls inlined.
- When the caller tiers up, it inlines `render` and then `tick` into itself and runs out of budget inside `tick`. `Envelope::tick` ×3, `OscQ32::tick_sine` ×2, `StepQ32::from_turns_float` ×2 and some `Segment::tick`s stayed calls.

At default `render` is 3 % slower than the caller's loop for one voice, 7 % for four with one tuning and 20 % for four alternating tunings; with more budget 4 %, 8 % and 13 %; without inlining the two are within a few percent. Default takes 1.6 to 2.1 times as long as with more budget, and no inlining 1.3 to 1.9 times as long as default. Why alternating tunings widen the gap was not traced, and neither were the `moon bench` rows above, whose closures V8 recompiles under the same budget. So the wasm-gc host figures for these prototypes depend on where V8 runs out of inlining budget in the calling code: four voices through `render` measured 1.5×, 2.4×, 1.4×, 1.5× and now 2.2× against the Double mirror across changes that kept their arithmetic, and the Double mirror was not examined under these flags. Stage C should time the browser's own call path after tier-up rather than read the ratio off `moon bench`. Other engines (Firefox, Safari) were not measured.

## Board estimate

[`voice-m33-count.py`](https://github.com/dowdiness/moondsp/blob/f4379f99cb3852735507d6803bc05166ddee562a/docs/performance/float-study/voice-m33-count.py) compiles [`scripts/float_study/m33_count`](https://github.com/dowdiness/moondsp/blob/f4379f99cb3852735507d6803bc05166ddee562a/scripts/float_study/m33_count/main.mbt) as Sapling's firmware is compiled (`-O3`, inlining on). It runs the result in the Unicorn emulator and counts executed instructions. It also runs Sapling's own `float_mul_add`, `float_sin_poly` and `osc_q32_f_poly` through closures, as Sapling's harness does, to convert instructions to cycles with the board times of those same parts in the image the voice was timed in (read from its serial log). The voice runs STRIKE's Kick and Snare, converted as the board parts convert them, and is counted as the board times it: one `tick` per closure call, the strike inside the block's first call, less the empty closure. `render` is counted separately; it calls the same `tick`, which keeps `tick` from being inlined into one caller only, as in the firmware image.

| Calibration part | Instructions per call, less empty call | Board µs per call | Cycles per instruction at 150 MHz |
|---|---:|---:|---:|
| `float_mul_add` | 7.0 | 0.0733 | 1.57 |
| `float_sin_poly` | 32.5 | 0.3281 | 1.51 |
| `osc_q32_f_poly` | 33.7 | 0.3299 | 1.47 |

| Prototype voice at 32 kHz | Instructions per sample | Estimate, µs per sample | Board, SRAM: slowest block ÷ 256 |
|---|---:|---:|---:|
| Struck every block, STRIKE's Kick and Snare, worst block (strike included) | 225.5 | 2.21–2.36 | 2.118 |
| Never struck | 154.2–155.0 | 1.51–1.62 | 1.548 |
| The code of this commit, struck every block, worst block | 217.2 | 2.13–2.28 | not measured |
| The code of this commit, never struck | 134.3–135.3 | 1.32–1.42 | not measured |

The first two rows count the code the board ran (`b6d987b6`); the last two the code of this commit, which no board has run. The never-struck figure falls inside its estimate, at 1.50 cycles per instruction. The struck one does not: it ran at 1.41 cycles per instruction, below the calibration parts' 1.47–1.57, so the estimate is about 4 % high for it. A first version of the count timed `render`, where `tick` had one caller and was inlined into the loop; it gave 214.5 and 152.7–153.0 instructions and put both figures inside the estimate, but it counted a different compiled loop from the one the board timed. The calibration itself moves with code placement: `float_mul_add` took 0.0666 µs in the image before the review fixes and 0.0733 µs here, one cycle.

Where the instructions go, per sample of the worst block, counted function by function in a build without inlining (406 in all), for the code the board ran. Inlining removes about half of that, mostly calls and `softfp` moves.

| Part | Instructions per sample |
|---|---:|
| nine segment ticks (six ramps, three envelopes, stage starts) | 135 |
| `Float` to Q0.32 conversions (`units_of_turns` ×3, `Float::to_int` ×5) | 103 |
| two sines (`OscQ32::tick_sine`, `sine_of_q32`, `sine_quarter`) | 83 |
| `HitVoice::tick` itself: blends, PM depth, drive curve with one `vdiv` | 74 |
| `render` loop and the strike | 11 |

Each `Float::to_int` compares NaN and both bounds before the C cast (core `float/to_int.mbt`, toolchain above), though `vcvt` already saturates and takes NaN to 0 on this core. The idle voice still costs 73 % of a struck one on the board (69 % in the emulator). Next experiments, in order:

1. A conversion without the redundant checks: tried, [below](#experiment-conversion-without-redundant-checks-2026-12-12).
2. Envelopes and ramps updated at control rate for a drum voice (#443 question 4).
3. Fewer per-sample stages.

None of them needs `Double`. This study stops after the first: the candidates are 11–12 times faster than the Double voice on the board, which is enough to decide the representation. Meeting the 2.0 µs gate belongs to #443's voice design (experiments 2 and 3).

For #327's target (four PM voices at 48 kHz, worst block ≤ 70 % including control and conversion), four of these voices measured 2,245 µs in their slowest 256-frame block from SRAM and 2,277 µs from flash: 42–43 % of the 5,333 µs block, or 46 % with #443's 182 µs conversion, before `control`. CHROMA's four Double PM tones (`timbre=B tones=4`) take 10,313 µs in the same image. At 32 kHz the four voices take 2,202 µs of 8,000 µs (28 %). A chord voice (two sines, one glide, one envelope) does less work per sample than this drum voice; it was not measured.

### Experiment: conversion without redundant checks (2026-12-12)

Core's `Float::to_int` compares NaN and both bounds before converting (core `float/to_int.mbt`, toolchain above). `units_of_turns`, behind the PM offset and both audio-path steps, now converts through the unchecked intrinsic `%f32.to_i32` on ranges each branch has proven: below half a turn `|turns · 2³²| < 2³¹`; below 128 turns the whole number `turns · 2²⁴` is under 2³¹, so `trunc` is not needed either; above that only the fraction is converted. The same units as before, at every finite exponent and both signs (`phase_test.mbt`), on all four backends.

| Cortex-M33, instructions | Before | After |
|---|---:|---:|
| `from_turns_float` below ½ turn, inlined (micro-benchmark, per call) | 13 | 15 |
| `from_turns_float` from ½ to 2 turns, inlined | 36 | 17 |
| the same without inlining | 43 / 61 | 26 / 31 |
| voice, worst struck block, per sample | 225.5 | **221.0** |
| voice, never struck, per sample | 154.2–155.0 | 154.3–155.3 |
| `Float::to_int` in the voice per sample, without inlining | 45.4 | 0.4 |

With inlining, GCC already removed the checks below half a turn, so the gain comes from PM offsets of half a turn or more (STRIKE's Snare peaks at 0.64 turn) and from dropping `trunc` there. At the 1.41 cycles per instruction the board showed for the struck voice, 221.0 instructions predict about **2.08 µs**: still over the 2.0 µs gate, by about 4 %. (The first count, of `render`, gave 214.5 → 209.2 and about 2.06 µs.) **Not measured on the board**: firmware UF2s are built (SRAM `93df575a…`, flash `570d0670…`); the board figures in the next section are from the code before this change.

### Changes since the board run

Each change after `b6d987b6` was counted with `voice-m33-count.py`, Cortex-M33 instructions per sample at 32 kHz, and none was measured on the board:

| Change | Worst struck block | `render` | Never struck |
|---|---:|---:|---:|
| The board run, `b6d987b6` | 225.5 | — | 154.2–155.0 |
| Conversion without redundant checks ([above](#experiment-conversion-without-redundant-checks-2026-12-12)) | 221.0 | — | 154.3–155.3 |
| Second review: the glide's landing test; an empty stage after a stage's last tick takes a tick, as in `Adsr` | 221.2 | — | 154.3–155.3 |
| The envelope's level is its segment's present value; an empty stage takes no tick (`3328d69d`) | 218.7 | 219.1 | 154.3–155.3 |
| `Ticks`, `OneShot` and `PitchDrop` (`254408e8`) | 217.1 | 217.5 | 154.3–155.3 |
| Two sine reads, the carrier read without an offset while the depth envelope is idle (`1f5cd51c`) | 218.1 | 218.5 | 134.3–135.3 |
| Typed refusals (`54f8b361`) | 218.1 | 218.5 | 134.3–135.3 |
| Review fixes: the depth envelope's stage read before its tick, silence a level of 0, `SampleRate`, `OneShot::strike_at_peak` (this commit) | 217.2 | 217.6 | 134.3–135.3 |

The never-struck voice now costs 62 % of the worst struck block in the emulator, against 69 % for the code the board ran. First versions that the table does not keep: 253.3 for the second review's envelope, which GCC no longer inlined into the voice; 231.3 and 169.3 for the first `OneShot`, whose `tick` inlined its stage start and grew too large to inline (`#inline(never)` on the cold stage start, emitted as `MOONBIT_NOINLINE`, restored it); 214.1 and 161.3–162.3 for the sine read split alone, which converted a zero offset on every sample of a never-struck voice.

Samples changed in three of these. `3328d69d` restarts a stage from the present level, which moved the restruck windows to the figures in [Composite voice](#composite-voice); that is the contract change. Two were not intended, and a review found them: `254408e8` decided silence by the amplitude envelope being idle, so a voice struck twice before it played glided from the first strike instead of starting from the second; `1f5cd51c` read the depth envelope's stage after its tick, so with a depth decay of no ticks the attack's last sample, depth 1, lost its modulation. Both are fixed in this commit, and the tests that hold them fail on `54f8b361`. The STRIKE tunings in the recorded windows have neither case, so those windows did not show them.

On wasm-gc four voices through `render` took 48.3 µs per block before the envelope rebuild, 30.2 after it, 52.9 with `OneShot`, 49.8 with the split sine read and 36.7 now (summed per tick: 29.5, 29.7, 29.7, 32.7, 35.4), each in a separate `moon bench` session. `#inline(never)` on `OneShot`'s stage start did not change it (54–55 µs with or without, one session). Earlier render-gap tables labeled their four-voice column "one tuning", but its caller's-loop half timed alternating tunings, the only four-voice caller variant then.

### State and settings as types

Each value or state that could be represented two ways, or checked twice, is one type, and nothing checks what a type already holds:

- `Ticks` is `Instant | Over(n ≥ 1)`. A stage or a ramp matches on it; nothing tests a length for zero, and `Segment::start` takes only `Over`'s count.
- `SampleRate` is checked once. A duration or smoothing time takes one instead of a `Double` rate it would check again, so a voice's four durations check its rate once.
- `HitVoice`'s envelopes are `OneShot`s, attack–decay envelopes with no gate and one silent state, idle. A struck voice was an ADSR with sustain 0 and an instant release, with two silent states, `Idle` and `Sustain` at 0, and stored a sustain level and release only to pass them back on every strike. A pitch drop from silence starts at its peak (`strike_at_peak`) instead of building an instant attack.
- Silence, for a strike, is a level of 0, as in STRIKE's voice: an idle voice, or one struck but not yet played. Deciding it by the stage alone was tried and changed a second strike before a tick (above).
- `HitTuning` holds `PitchDrop`, `NoDrop | Drop(step~, modulator_step~, decay~)`, instead of a `Bool` beside three values that meant nothing without it. A drop ratio below 1 is refused, the drop's decay is checked even when there is no drop, the depth decay's share must lie in [0, 1], and the drive must be at least 1, as STRIKE's is, where the drive curve divides by at least 1 (below 1 it amplifies rounding near full scale, past ±1, and toward 0 it divides by 0), so whether the share, the drive, the drop ratio or a duration is refused does not depend on another setting; the steps are refused only when a product with a ratio overflows `Float`. A property over settings with one argument outside its domain found the share's: a negative share was accepted with a decay of 0 s, and a review found a share of 10⁶ accepted with it too.
- `OscQ32` reads a sine with or without an offset as two operations, so nothing tests an offset for 0 per sample. `HitVoice` reads the carrier without one while its depth envelope is idle, taking the stage before the depth tick: an envelope idle before its tick plays 0, while one idle after its tick may just have played its attack's last 1.
- Preparing a setting has one way to fail: it raises `InvalidSetting`, which says why (`NotFinite` for NaN or an infinity, `Negative`, `NotARate`, `TooLong`, `TooSlow`, `OutOfRange` for a finite value outside its range). Before, `Ticks`, `SustainLevel` and `StepQ32::from_turns` aborted, `Smoothing::of_seconds` returned `None`, and `HitTuning` aborted with a message. The tests check each refusal's variant on every backend; the `panic` tests they replaced were not enforced on native. `StepQ32::from_turns_float` stays total: it is the audio-path conversion, where a non-finite step is defined to hold the phase. The study's comparison variants keep aborting, as `dsp`'s `from_valid` constructors they mirror do.
- Two tests remain on purpose. `Ramp::set_target` does not restart a ramp already heading for the same value: a transition of the ramp, not a check of its input. An envelope stage starts only for a positive, finite share of its distance: a decay toward a sustain level of 1 never rises from below it, so its share is infinite and it has nothing to cover. A share just above 1 does occur, where a line longer than about 2²⁴ ticks rounds past its start, and starts the whole stage; a guard of (0, 1], tried first, skipped such a release.

### MoonBit representation, checked in generated code (moonc `v1.0.0-rc1`)

What each language feature compiles to decided which state can be a type:

| Feature | native C (and Cortex-M33) | wasm-gc |
|---|---|---|
| `#valtype` enum with payloads | a tagged union inline in its owner; changing variant writes fields, no allocation | `struct.new` on every new value |
| ordinary enum with payloads | `moonbit_malloc` and `decref` on every new value | `struct.new` |
| enum without payloads (`Stage`) | an integer | an integer |
| `#valtype` struct with a `mut` field | refused by the compiler | — |
| single-field tuple struct (`struct T(Float)`) | the bare field, no wrapper; the compiler refuses `#valtype` on it as "guaranteed unboxed" | the bare field |
| `#inline(never)` | `MOONBIT_NOINLINE`, which GCC keeps | a call |

So state that changes inside `tick` stays a payload-free tag plus a preallocated `Segment`: a payload enum would allocate on wasm-gc, where the browser renders. Payload enums hold prepared values (`Ticks`, `PitchDrop`), which are made outside the render path and only read on it. Read-only `pub` enums keep their invariants: another package can match `Over(n)` but cannot make one.

Also checked and not used: `#inline` on the per-sample functions made the wasm-gc host times worse in `voice-render-gap.py` (one voice through `render` 9.8 → 11.7 µs, four in the caller's loop 30 → 38 µs), so it is not a fix for V8's inlining budget; `#borrow` would remove nothing, as the native per-sample path has no reference-count operations; `moon prove` reasons over unbounded integers, without `Float` and with local mutation only, so it cannot state Q0.32 wraparound or the binary32 bounds.

## Board measurements

Measured 2026-12-12 on a Pico 2 H at 150 MHz, Sapling `38ac873` with the parts below, three full rounds from SRAM and three from flash. Each `part=` line agrees across rounds within 0.001 µs per call from SRAM and 0.003 µs from flash; its slowest block within 1.1 µs and 16 µs. Both images print `38ac873-dirty` (the bench packages are copied in and moondsp is linked from Sapling's checkout); the UF2s are identified by SHA-256 below. These are the prototypes of `b6d987b6`; every later change was counted only in the emulator ([Changes since the board run](#changes-since-the-board-run)). Logs, saved by the owner straight from the terminal: [SRAM](board/2026-12-12-voice-sram-81a2ee8d.txt), [flash](board/2026-12-12-voice-flash-b5258b85.txt).

| UF2 | Code | `.text` | SHA-256 |
|---|---|---:|---|
| `bench-fv-sram.uf2` | SRAM (`-DSAPLING_COPY_TO_RAM=ON`, `.text` at 0x20000120) | 165,796 B | `81a2ee8dedca1305ba55b24881387c884eadeba7fea856ec34dd27669e2061cb` |
| `bench-fv-flash.uf2` | flash, XIP | 165,924 B | `b5258b85d132d8b21e2de8e16f280e4a5af0f4d6371fa76cf7d02489585ad83b` |

The parts add 19,776 B of `.text` to the flash build (146,148 B without them). Disassembling both ELFs shows soft-double calls only in setup and in the Double comparison parts; no timed `fv_` part, renderer or `HitVoice` method calls the allocator.

| Voice at 32 kHz, µs per sample | Double, SRAM: mean / slowest block ÷ 256 | Candidates, SRAM | Double, flash | Candidates, flash |
|---|---:|---:|---:|---:|
| **Struck every block, alternating Kick and Snare (gate)** | 24.47 / 24.63 | 2.083 / **2.118** | 24.57 / 24.93 | 2.069 / **2.236** |
| Restruck with one tuning | 20.97 / 21.03 | 1.957 / 1.966 | 21.10 / 21.27 | 1.950 / 2.060 |
| Ringing (60 s, no drop) | 19.73 / 19.78 | 1.745 / 1.759 | 19.83 / 19.93 | 1.752 / 1.841 |
| Never struck | 17.03 / 17.04 | 1.538 / 1.548 | 17.14 / 17.79 | 1.546 / 1.700 |

**The gate is not met**: 2.118 µs from SRAM and 2.236 µs from flash against 2.0 µs (target 1.0).

| Part, µs per call | Sapling baseline, SRAM / flash | Prototype part | SRAM / flash |
|---|---:|---|---:|
| Sine, 48 kHz | 2.385 / 2.412 (`osc_sine`, `dsp`'s `Oscillator`); 1.880 / 1.881 (`osc_d_trig`) | `fv_osc_q32` | 0.273 / 0.274 |
| PM pair, modulator step converted every sample | 6.044 / 6.099 (`osc_pm_pair`) | `fv_pm_pair_q32` | 0.905 / 0.898 |
| Step on the audio path | 0.586 / 0.580 (`step_scale`) | `fv_step_from_float` | 0.167 / 0.160 |
| Moving ramp | none (#450) | `fv_ramp_double_moving` / `fv_ramp_moving` | 0.682 / 0.669; 0.181 / 0.175 |
| Decaying envelope, 32 kHz | 1.368 / 1.395 (`adsr_decaying`) | `fv_adsr_double_decaying` / `fv_adsr_float_decaying` / `fv_envelope_decaying` | 0.761 / 0.748; 0.227 / 0.201; 0.256 / 0.237 |
| Sustaining envelope | 0.393 / 0.420 (`adsr_sustain`) | `fv_envelope_sustain` | 0.133 / 0.127 |
| Glide | 3.626 / 3.617 (`smoother_gliding`) | `fv_glide_double` / `fv_glide_q32` | 1.420 / 1.414; 0.507 / 0.507 |

Every `fv_` part and renderer made 0 allocations.

Before the review fixes, three other images were measured ([SRAM](board/2026-12-11-voice-sram-fe100535.txt), UF2 `fe100535…`; [flash](board/2026-12-11-voice-flash-dd425bd4.txt), UF2 `dd425bd4…`; and an earlier SRAM image whose envelope bench parts allocated a closure per call, [log](board/2026-12-11-voice-sram-2fc797c3.txt), UF2 `2fc797c3…`). The first two gave 2.049 µs (SRAM) and 2.131 µs (flash) for the struck voice, the closure-allocating image 2.079 µs. The fixes changed the timed code (the envelope stores the level it plays, the glide's landing test, the PM pair's per-sample step conversion, the Double parts' return type) and the code placement, so the two runs are not a measurement of any one change. Placement alone moves parts that did not change: between the two SRAM images `float_mul_add` went from 0.0666 to 0.0733 µs, and Sapling's Double voice from flash from 26.73 to 24.93 µs.

To repeat the run in Sapling (`38ac873`, bench at `instruments/bench`):

1. Copy `proto/float_voice/*.mbt` and `proto/float_voice/study/*.mbt`, without `*_test.mbt`, into `instruments/float_voice/` and `instruments/float_voice/study/`.
2. Give the first a `moon.pkg` importing `moonbitlang/core/{double,float,math}`, and the study package one importing `dowdiness/sapling-instruments/float_voice` and `moonbitlang/core/math`.
3. Add both to `instruments/bench/moon.pkg`.
4. Append [`scripts/float_study/sapling_parts/parts.mbt`](https://github.com/dowdiness/moondsp/blob/f4379f99cb3852735507d6803bc05166ddee562a/scripts/float_study/sapling_parts/parts.mbt) to `instruments/bench/main.mbt` and wire it into `round()` and `render_costs` as its header says. In `main_wbtest.mbt` the counts become 41 parts and 11 renderers.
5. Build with and without `-DSAPLING_COPY_TO_RAM=ON`.

Not covered: the ESP32-S3, DMA underruns and `convert` in a playing firmware, and a listening comparison.

## Reproduction

At [`f4379f99`](https://github.com/dowdiness/moondsp/tree/f4379f99cb3852735507d6803bc05166ddee562a):

```sh
NEW_MOON_MOD=0 moon test proto/float_voice proto/float_voice/study --target all
NEW_MOON_MOD=0 moon bench --target native -p dowdiness/moondsp/proto/float_voice/study   # also wasm-gc, js
python3 scripts/check-native-render-allocations.py
python3 docs/performance/float-study/voice-codegen.py
uv run --with 'unicorn==2.1.4' --with 'pyelftools==0.33' docs/performance/float-study/voice-m33-count.py
python3 docs/performance/float-study/voice-render-gap.py
```

The tests, the allocation check, `voice-codegen.py` and the emulator count reproduce exactly on the code of that commit; `moon bench` and `voice-render-gap.py` reproduce within host noise. The board figures need Sapling and a board ([Board measurements](#board-measurements)). The probes are packages under `scripts/float_study`, so `moon check` type-checks them with the workspace; the bench parts are checked against stand-ins for Sapling's packages (`sapling_stub`), not against Sapling. CI (`.github/workflows/float-study.yml`) also runs `voice-codegen.py` and the emulator count, without checking the count's figures.
