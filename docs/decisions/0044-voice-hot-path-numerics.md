# ADR-0044: The voice hot path runs in Float and Q0.32, with Double only where a value is prepared

- **Status:** Proposed (draft for review in the #458 stage A–B PR; no production code follows it yet)
- **Date:** 2026-12-11
- **Source:** [Issue #458](https://github.com/dowdiness/moondsp/issues/458) stages A and B; [prototypes, criteria and measurements](../performance/float-study/voice.md); [inventory of Double and Float uses](../performance/float-study/inventory.md)
- **Refines:** [ADR-0042](0042-float-dsp-signals.md) decision 2, for oscillator phase, `PhaseStep`, `ParamRamp`, `ParamSmoother` and `Adsr`
- **Related:** [ADR-0027: allocation-free trigonometry](0027-scalar-trig-leaf.md), #327, #443, #450

## Context

ADR-0042 made `Float` the signal type and kept oscillator phase and `PhaseStep` in `Double`. On the RP2350, whose FPU is single precision only, every `Double` operation or comparison is a library call: a multiply-add takes 0.41 µs in `Double` and 0.07 µs in `Float`. A STRIKE voice struck every block takes 24.6 µs per sample in its slowest block, against Sapling's gate of 2.0 µs; a voice that is never struck still takes 69 % of that. Measured on the board, a sine with a `Double` phase narrowed once costs 0.69 µs and one with a Q0.32 phase 0.33 µs. The per-sample Double work in `dsp` today is a division in `Adsr::tick` and in a moving `ParamRamp::tick`, two `is_finite` checks and four range comparisons in `Smoothable for PhaseStep`, `floor` or `trunc` in phase folding and readout, and a Float-to-Double-to-Float round trip in every oscillator tick.

The candidates in `proto/float_voice` meet every criterion fixed before comparison. Their per-sample code on Cortex-M33 calls no software double routine and allocates nothing; neither does a strike or a gate, which use no `Double`. The comparison variants in `proto/float_voice/study` separate the effects of precision, sine approximation and algorithm. Two of them fail and are recorded as counterexamples: a binary32 phase stops at 1 mHz, and a binary32 envelope that accumulates its level ends a 60 s decay 0.79 % early.

## Decision (proposed)

1. **Phase and `PhaseStep` are Q0.32.** The phase is a `UInt` fraction of a turn that wraps by overflow. `PhaseStep` holds a two's-complement `Int`, so folding into [−½, ½), negative steps and whole-turn offsets cost nothing. Every conversion to Q0.32 truncates toward zero modulo 2³², by one rule: a step built from Hz in `Double` where it is validated today (`PhaseStep(freq_hz, sample_rate)`), a `Float` step computed on the audio path, and a PM offset. A step therefore plays at most one unit slow on the grid `sr / 2³²` (11.2 µHz at 48 kHz), and a step under one unit is zero: below 11.2 µHz at 48 kHz an oscillator holds still. That is the representable domain, documented at the type. A non-finite audio-path step is a zero step, as a graph oscillator's phase holds at a non-finite frequency. `PhaseStep::scale` becomes a preparation operation; per-sample frequency modulation goes through the `Float` conversion.

2. **The sine is a `Float` polynomial on the Q0.32 phase.** The phase is folded into a quarter turn in integers, then a degree-9 odd minimax polynomial runs in `Float`, with an error of at most 2.1e-7 and a waveform error at or below −145 dBc. It has no range reduction, no call and no allocation on any backend. It belongs in `trig` beside the existing kernel (ADR-0027): scalar, allocation-free, for the oscillator's domain. Biquad design keeps `Double` `sin`/`cos`, which it runs only at setup. Core `@math.sinf` is not used, because it allocates on every native call in the toolchain measured.

3. **Phase modulation stays a non-accumulating `Float` offset.** It converts to Q0.32 exactly to 2⁻³² turn below half a turn, and exactly beyond, where binary32 has no finer bits. A non-finite offset makes only that sample NaN, as today.

4. **Ramps and envelope stages are one primitive, a counted segment.** A segment returns `end − left·step` and counts `left` down: nothing accumulates, the last tick is the end exactly, and no value passes it, so no clamp is needed.
   - A ramp is one segment whose `step` is divided when the target changes.
   - An envelope stage is one segment at the stage's rate. Stage lengths are whole ticks (`⌈seconds · rate⌉`, as `RampTime`), so a whole stage takes exactly its length. A stage that restarts partway takes `⌈share · length⌉` ticks, and its line is anchored at its end; examples are a retrigger from a ringing level and a release from below sustain. A stage with nothing to cover takes no tick. Sustain and idle are segments at rest.
   - Durations and the sustain level are types checked when made, so `configure`, `gate_on` and `gate_off` check nothing and use no `Double`; a stage start costs two `Float` divisions and a `ceil`.
   - This changes behavior. `Adsr` adds from the start and checks its accumulated level, so a stage can end one tick late: a 144-sample attack takes 145. A restart from a ringing level differs from `Adsr` by less than one stage step. In a phase-modulation voice either difference reaches the carrier, by −32 to −53 dBFS in the 10 ms after a strike. Stage C states the new rule and replaces the affected expectations.

5. **A glide holds its exact step and carries its fraction.** `StepSmoother` keeps the current step as an exact Q0.32 integer. Each tick it moves `share · (target − current)` plus the carried fraction, truncated to whole units, and carries the rest. Its error is at most one binary32 rounding of each tick's move. Nothing stalls however long the time constant; the glide ends on its target with a last jump under one unit, stays within 0.1 cent of `ParamSmoother[PhaseStep]`, and keeps a 10 s time constant within 5e-7. The share is `−expm1(−1 / (seconds · rate))`, checked once in `Smoothing` (as `SmoothingTime` is today), so a tick checks neither the weight nor the mean.

6. **`Double` stays where a value is prepared, never per sample or per event.** Hz, seconds and ratios keep their `Double` authoring types and convert once where they become `PhaseStep`, `Ticks`, `SustainLevel` or `Smoothing`. There is no widen–narrow pair between nodes or inside a tick, and no parallel `Double` implementation, precision flag or fallback. `dsp`'s current `Double` code stays the reference only until stage C replaces it; the prototypes do not ship.

## Invariants

- Render allocates nothing; a tick's result does not depend on block partition.
- A stage, ramp or glide ends on its exact end value; levels within a stage and steps within a glide are monotone.
- PM offsets never accumulate into the phase; reset and `copy_state_from` keep their meaning. Copying an envelope's state goes on from the copied level at the destination's own rate.
- Per-sample code on Cortex-M33 calls no `__aeabi_d*` routine, uses no double-precision instruction and converts nothing to `Double`. `docs/performance/float-study/voice-codegen.py` checks this; `scripts/check-native-render-allocations.py` checks the allocations.

## Consequences

- The voice hot path runs no `Double` arithmetic per sample or per event, but that is not quite enough for Sapling's gate. A STRIKE-shaped voice from these parts executes 214 instructions per sample on Cortex-M33 in an emulator, an estimated 2.1–2.2 µs, just over 2.0 µs. The board measures 24.6 µs for STRIKE's Double voice; that comparison is an estimate against a measurement until a board run confirms it. The remaining cost is per-sample work in segments, checked conversions and the voice itself, not precision. That is a design question for #443 (control-rate envelopes and ramps for a drum voice), not a reason to revisit `Float`.
- On the JS backend each binary32 operation is a `Math.fround`: the candidate voice is 14 % slower than the `Double` one on the host. The browser renders on wasm-gc, where it is 45 % faster. JS gets no separate numeric path.
- Phase readouts for Saw, Square, Triangle and the PolyBLEP oscillator need their own Q0.32 conversion and tests; `bandlimited_osc.mbt` was not prototyped.
- `PhaseStep::turns()` stays exact (`units / 2³²` in `Double`). Equality and ordering of steps follow the folded integer.

## Alternatives

- **Keep `Double` phase, narrowed once for a `Float` sine** (ADR-0042 as written): meets every precision criterion, but costs 0.69 µs a sine on the board against 0.33 µs. In a two-oscillator voice that difference alone is 36 % of the 2.0 µs gate.
- **binary32 phase:** fastest to write, but a 1 mHz step at 0.5 turn is lost entirely and the frequency error reaches 0.06 cent at 20 Hz.
- **Accumulated `Float` envelope** with precomputed increments: ends long stages early (0.79 % at 60 s); rejected.
- **Envelope stages anchored at their start** (`from + k·step`, as `Adsr` adds): follows `Adsr` on restarts but needs a clamp on every tick to stay short of the end, and a ramp would be a second primitive.
- **A glide that keeps only the remaining distance as a `Float`:** loses up to 2⁻²⁵ of that distance every tick, 0.027 Hz near 0 Hz; failed the glide criterion.
- **A lookup table for the sine:** not needed; the polynomial already meets the distortion criterion with 10 `Float` operations.
- **A numeric type parameter on the processors:** no generated-code evidence calls for it; one representation per operation suffices.

## Open questions

1. Generic `ParamRamp[T]`: count ticks through `Smoothable` with a weight `left·(1/N)` from one multiply, which then needs a law that `toward` is monotone in its weight, or restrict ramps to types with a difference.
2. Whether core's checked `Float::to_int` (five a sample in the prototype voice, 45 instructions) can be avoided where the range is known.
3. A segment's line stays between its ends while `1/length` exceeds about three binary32 rounding steps, about 2²² ticks (87 s at 48 kHz). Longer stages were not tested.

## Verification

The tests in `proto/float_voice` and `proto/float_voice/study` pass on native, wasm, wasm-gc and JS with identical recorded values. Stage C moves each passing candidate into `dsp`, runs those tests against the production types, and keeps `dsp`'s current behavior as the comparison only within the short windows the criteria allow. Before claiming a voice budget, measure the items listed in [voice.md](../performance/float-study/voice.md#board-measurements) on the board, from SRAM and flash, in the same firmware image as the `Double` parts.
