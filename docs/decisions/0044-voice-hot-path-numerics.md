# ADR-0044: The voice hot path runs in Float and Q0.32, with Double only where a value is prepared

- **Status:** Accepted 2026-12-12. The #458 stage A–B prototypes in `proto/float_voice` meet it; no production code follows it yet, and stage C implements it in `dsp`.
- **Date:** 2026-12-11
- **Source:** [Issue #458](https://github.com/dowdiness/moondsp/issues/458) stages A and B; [prototypes, criteria and measurements](../performance/float-study/voice.md); [inventory of Double and Float uses](../performance/float-study/inventory.md)
- **Refines:** [ADR-0042](0042-float-dsp-signals.md) decision 2, for oscillator phase, `PhaseStep`, `ParamRamp`, `ParamSmoother` and `Adsr`
- **Related:** [ADR-0027: allocation-free trigonometry](0027-scalar-trig-leaf.md), #327, #443, #450

## Context

ADR-0042 made `Float` the signal type and kept oscillator phase and `PhaseStep` in `Double`. On the RP2350, whose FPU is single precision only, every `Double` operation or comparison is a library call: a multiply-add takes 0.40 µs in `Double` and 0.07 µs in `Float`. A STRIKE voice struck every block takes 24.6 µs per sample in its slowest block, against Sapling's gate of 2.0 µs; a voice that is never struck still takes 69 % of that. Measured on the board in one firmware image, Sapling's sine with a `Double` phase narrowed once costs 0.694 µs (`osc_dphase_f_poly`) and its sine with a Q0.32 phase 0.330 µs (`osc_q32_f_poly`). The per-sample Double work in `dsp` today is a division in `Adsr::tick` and in a moving `ParamRamp::tick`, two `is_finite` checks and six comparisons in `Smoothable for PhaseStep`, `floor` or `trunc` in phase folding and readout, and a Float-to-Double-to-Float round trip in every oscillator tick.

The candidates in `proto/float_voice` meet the criteria fixed before comparison but one. The composite voice misses its −80 dBFS criterion after a strike from silence with STRIKE's stage lengths (−53.1 dBFS), from stage timing on both sides (decision 4); it holds only with lengths `Adsr` reaches exactly, a restriction added after the first run. Their per-sample code on Cortex-M33 calls no software double routine and allocates nothing; neither does a strike or a gate, which use no `Double`. The comparison variants in `proto/float_voice/study` separate the effects of precision, sine approximation and algorithm. Three of them fail and are recorded as counterexamples: a binary32 phase stops at 1 mHz, a binary32 envelope that accumulates its level ends a 60 s decay 0.79 % early, and `dsp`'s per-tick ramp division in `Float` drifts 4.5e-4 from the line.

## Decision

1. **Phase and `PhaseStep` are Q0.32.** The phase is a `UInt` fraction of a turn that wraps by overflow. `PhaseStep` holds a two's-complement `Int`, so folding into [−½, ½), negative steps and whole-turn offsets cost nothing. Every conversion to Q0.32 truncates toward zero modulo 2³², by one rule: a step built from Hz in `Double` where it is validated today (`PhaseStep(freq_hz, sample_rate)`), a `Float` step computed on the audio path, and a PM offset. A step therefore plays at most one unit slow on the grid `sr / 2³²` (11.2 µHz at 48 kHz), and a step under one unit is zero: below 11.2 µHz at 48 kHz an oscillator holds still. That is the representable domain, documented at the type. A non-finite audio-path step is a zero step, as a graph oscillator's phase holds at a non-finite frequency. `PhaseStep::scale` becomes a preparation operation; per-sample frequency modulation goes through the `Float` conversion.

2. **The sine is a `Float` polynomial on the Q0.32 phase.** The phase is folded into a quarter turn in integers, then a degree-9 odd minimax polynomial runs in `Float`, with an error of at most 2.1e-7 and a waveform error at or below −145 dBc. It has no floating-point range reduction, no call and no allocation on any backend. The phase representation does not change waveform error: a `Double` phase folded first and narrowed into the same polynomial measures the same −145.1 dBc. Q0.32 is chosen for cost and for keeping `Double` off the per-sample path (decision 1). It belongs in `trig` beside the existing kernel (ADR-0027): scalar, allocation-free, for the oscillator's domain. Biquad design keeps `Double` `sin`/`cos`, which it runs only at setup. Core `@math.sinf` is not used, because it allocates on every native call in the toolchain measured.

3. **Phase modulation stays a non-accumulating `Float` offset.** It converts to Q0.32 exactly to 2⁻³² turn below half a turn, and exactly beyond, where binary32 has no finer bits. A non-finite offset makes only that sample NaN, as today.

4. **Ramps and envelope stages are one primitive, a counted segment.** A segment returns `end − left·step` and counts `left` down: nothing accumulates, the last tick is the end exactly, and no value passes it, so no clamp is needed.
   - A ramp is one segment whose `step` is divided when the target changes.
   - An envelope stage is one segment at the stage's rate. Stage lengths are whole ticks (`⌈seconds · rate⌉`, as `RampTime`), so a whole stage takes exactly its length. A stage that restarts partway takes `⌈share · length⌉` ticks, and its line is anchored at its end; examples are a retrigger from a ringing level and a release from below sustain. A stage with nothing to cover takes no tick. Sustain and idle are segments at rest. The envelope keeps the level it last played, so a gate or a copy right after a partial start begins from that level, not from the line's anchored start.
   - Durations and the sustain level are types checked when made, so `configure`, `gate_on` and `gate_off` check nothing and use no `Double`; a stage start costs two `Float` divisions and a `ceil`.
   - This changes behavior. `Adsr` adds from the start and checks its accumulated level, so a stage can end one tick late: a 144-sample attack takes 145. Whole ticks also round a length up: 35 ms at 48 kHz is 1680.0000000000002 samples in `Double`, so 1681 ticks where `Adsr` moves 1/1680.0000000000002 a tick. A restart from a ringing level differs from `Adsr` by less than one stage step. In a phase-modulation voice each difference reaches the carrier, by −32 to −53 dBFS in the 10 ms after a strike; this is why the voice criterion fails with STRIKE's lengths. Stage C states the new rule and replaces the affected expectations.

5. **A glide holds its exact step and carries its fraction.** `StepSmoother` keeps the current step as an exact Q0.32 integer. Each tick it moves `share · (target − current)` plus the carried fraction, truncated to whole units, and carries the rest. A tick rounds the distance (beyond 2²⁴ units), the product and the sum in binary32, and a move that falls short of the target only by the rounding of the distance takes it. The share is `−expm1(−1 / (seconds · rate))`, checked once in `Smoothing` (as `SmoothingTime` is today), so a tick checks neither the weight nor the mean. `Smoothing` refuses shares below 2⁻²⁴ (time constants above about 349.5 s at 48 kHz): below that, the carry stops growing and a glide stalls one unit short. Within that range the glide ends on its target with a last jump of at most one unit (11.2 µHz at 48 kHz), stays within 0.1 cent of `ParamSmoother[PhaseStep]` or within 0.02 Hz near 0 Hz, and keeps a 10 s time constant within 5e-7. `SmoothingTime` accepts longer time constants today; stage C narrows that range for `PhaseStep`.

6. **`Double` stays where a value is prepared, never per sample or per event.** Hz, seconds and ratios keep their `Double` authoring types and convert once where they become `PhaseStep`, `Ticks`, `SustainLevel` or `Smoothing`. There is no widen–narrow pair between nodes or inside a tick, and no parallel `Double` implementation, precision flag or fallback. `dsp`'s current `Double` code stays the reference only until stage C replaces it; the prototypes do not ship.

## Invariants

- Render allocates nothing; a tick's result does not depend on block partition.
- A stage, ramp or glide ends on its exact end value; levels within a stage and steps within a glide are monotone.
- PM offsets never accumulate into the phase; reset and `copy_state_from` keep their meaning. Copying an envelope's state goes on from the copied level at the destination's own rate.
- Per-sample code on Cortex-M33 calls no `__aeabi_d*` routine, uses no double-precision instruction and converts nothing to `Double`. `docs/performance/float-study/voice-codegen.py` checks this for the prototypes by following calls from their per-sample roots; stage C retargets it at the production symbols. `scripts/check-native-render-allocations.py` checks the allocations.

## Consequences

- The voice hot path runs no `Double` arithmetic per sample or per event, but that is not quite enough for Sapling's gate. On the Pico 2 H a STRIKE-shaped voice from these parts takes 2.118 µs per sample in its slowest block from SRAM and 2.236 µs from flash, over the 2.0 µs gate; STRIKE's Double voice takes 24.63 µs and 24.93 µs in the same firmware image. An emulator count calibrated against the same image's parts predicted 2.10–2.25 µs. The remaining cost is per-sample work in segments, checked conversions and the voice itself, not precision. That is a design question for #443 (control-rate envelopes and ramps for a drum voice), not a reason to revisit `Float`.
- On the JS backend each binary32 operation is a `Math.fround`: the candidate voice takes 25 % more time than the `Double` one on the host. The browser renders on wasm-gc, where it takes 41 % less time (1.7×). JS gets no separate numeric path.
- Phase readouts for Saw, Square, Triangle and the PolyBLEP oscillator need their own Q0.32 conversion and tests; `bandlimited_osc.mbt` was not prototyped.
- `PhaseStep::turns()` and `freq_hz()` return the quantized step, exactly (`units / 2³²` in `Double`): up to one unit (`sr / 2³²`) smaller in magnitude than the Hz requested. Equality and ordering follow the folded integer, so two frequencies less than one unit apart compare equal. Expectations such as `PhaseStep(440.0, rate).freq_hz(rate) == 440.0` no longer hold; stage C replaces them.

## Alternatives

- **Keep `Double` phase, narrowed once for a `Float` sine** (ADR-0042 as written): meets every precision criterion, and folded before narrowing it has the same waveform error as Q0.32. It costs more on the board: 0.694 µs a sine against 0.330 µs in Sapling's own parts, one firmware image. In a two-oscillator voice that difference alone is 36 % of the 2.0 µs gate, and the voice keeps `Double` per sample.
- **binary32 phase:** fastest to write, but a 1 mHz step at 0.5 turn is lost entirely and the frequency error reaches 0.06 cent at 20 Hz.
- **Accumulated `Float` envelope** with precomputed increments: ends long stages early (0.79 % at 60 s); rejected.
- **Envelope stages anchored at their start** (`from + k·step`, as `Adsr` adds): follows `Adsr` on restarts but needs a clamp on every tick to stay short of the end, and a ramp would be a second primitive.
- **A glide that keeps only the remaining distance as a `Float`:** loses up to 2⁻²⁵ of that distance every tick, 0.027 Hz near 0 Hz; failed the glide criterion.
- **A lookup table for the sine:** not needed; the polynomial already meets the distortion criterion with 10 `Float` operations.
- **A numeric type parameter on the processors:** no generated-code evidence calls for it; one representation per operation suffices.

## Open questions

1. Generic `ParamRamp[T]`: count ticks through `Smoothable` with a weight `left·(1/N)` from one multiply, which then needs a law that `toward` is monotone in its weight, or restrict ramps to types with a difference.
2. Core's checked `Float::to_int` is avoided where the range is proven: the prototype converts through the unchecked intrinsic, 5.3 fewer instructions per sample in the voice's worst block, an estimated 2.06 µs, not yet measured on the board. Whether stage C should rely on the intrinsic, or core should expose a range-checked-once conversion, is open.
3. A segment's line stays between its ends while `1/length` exceeds about three binary32 rounding steps, about 2²² ticks (87 s at 48 kHz). Longer stages were not tested.

## Verification

The tests in `proto/float_voice` and `proto/float_voice/study` pass on native, wasm, wasm-gc and JS with identical recorded values. Stage C moves each passing candidate into `dsp`, runs those tests against the production types, and keeps `dsp`'s current behavior as the comparison only within the short windows the criteria allow. The board items in [voice.md](../performance/float-study/voice.md#board-measurements) were measured from SRAM and flash in the same firmware image as the `Double` parts; repeat them when stage C changes a part.
