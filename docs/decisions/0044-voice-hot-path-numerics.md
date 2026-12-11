# ADR-0044: The voice hot path runs in Float and Q0.32, with Double only where a value is prepared

- **Status:** Proposed (draft for review in the #458 stage A–B PR; no production code follows it yet)
- **Date:** 2026-12-11
- **Source:** [Issue #458](https://github.com/dowdiness/moondsp/issues/458) stages A and B; [prototypes, criteria and measurements](../performance/float-study/voice.md); [inventory of Double and Float uses](../performance/float-study/inventory.md)
- **Refines:** [ADR-0042](0042-float-dsp-signals.md) decision 2, for oscillator phase, `PhaseStep`, `ParamRamp`, `ParamSmoother` and `Adsr`
- **Related:** [ADR-0027: allocation-free trigonometry](0027-scalar-trig-leaf.md), #327, #443, #450

## Context

ADR-0042 made `Float` the signal type and kept oscillator phase and `PhaseStep` in `Double`. On the RP2350, whose FPU is single precision only, every `Double` operation or comparison is a library call: a multiply-add takes 0.41 µs in `Double` and 0.07 µs in `Float`. A STRIKE voice struck every block takes 24.6 µs per sample in its slowest block, against Sapling's gate of 2.0 µs; a voice that is never struck still takes 69 % of that. Measured on the board, a sine with a `Double` phase narrowed once costs 0.69 µs and one with a Q0.32 phase 0.33 µs. The per-sample Double work in `dsp` today is a division in `Adsr::tick` and in a moving `ParamRamp::tick`, two `is_finite` checks and four range comparisons in `Smoothable for PhaseStep`, `floor` or `trunc` in phase folding and readout, and a Float-to-Double-to-Float round trip in every oscillator tick.

The prototypes in `proto/float_voice` meet the criteria fixed before comparison, with two exceptions recorded as counterexamples, and their per-sample code on Cortex-M33 calls no software double routine and allocates nothing. Two candidates failed: a binary32 phase stops at 1 mHz, and a binary32 envelope that accumulates its level ends a 60 s decay 0.79 % early.

## Decision (proposed)

1. **Phase and `PhaseStep` are Q0.32.** The phase is a `UInt` fraction of a turn that wraps by overflow. `PhaseStep` holds a two's-complement `Int`, so folding into [−½, ½) and negative steps cost nothing. A step is built from Hz in `Double` where it is validated today (`PhaseStep(freq_hz, sample_rate)`), rounded to the nearest unit. The frequency grid is `sr / 2³²` (11.2 µHz at 48 kHz). A step under half a unit becomes zero: below 5.6 µHz at 48 kHz an oscillator holds still. That is the representable domain, documented at the type. A step computed on the audio path arrives as `Float` turns and converts with one multiply and one conversion. A non-finite one becomes a zero step, as a graph oscillator's phase holds at a non-finite frequency. `PhaseStep::scale` becomes a preparation operation; per-sample frequency modulation goes through the `Float` conversion.

2. **The sine is a `Float` polynomial on the Q0.32 phase.** The phase is folded into a quarter turn in integers, then a degree-9 odd minimax polynomial runs in `Float`, with an error of at most 2.1e-7 and a waveform error at or below −145 dBc. It has no range reduction, no call and no allocation on any backend. It belongs in `trig` beside the existing kernel (ADR-0027): scalar, allocation-free, for the oscillator's domain. Biquad design keeps `Double` `sin`/`cos`, which it runs only at setup. Core `@math.sinf` is not used, because it allocates on every native call in the toolchain measured.

3. **Phase modulation stays a non-accumulating `Float` offset.** It converts to Q0.32 exactly to 2⁻³² turn below half a turn, and exactly beyond, where binary32 has no finer bits. A non-finite offset makes only that sample NaN, as today.

4. **Ramps and envelopes count ticks; their levels are computed, not accumulated.** A ramp returns `target − left·step` with `step` divided when the target changes, and lands on its target on tick N. An `Adsr` stage takes ⌈length⌉ ticks, computed in `Double` when the stage or its parameters change, never in `tick`. Tick `k` returns `from + k·step` in `Float`, held short of the end, and the last tick returns the exact end. This changes behavior: where `Adsr`'s accumulated level overshoots a whole number of ticks (a 144-sample attack takes 145), the counted stage ends one tick earlier. In a phase-modulation voice the shifted depth and pitch-drop envelopes move the carrier by up to −33 dBFS in the 10 ms after a strike. Stage C states the new rule and replaces the affected expectations.

5. **A smoothing weight is checked once.** `SmoothingTime` already guarantees a finite weight in [0, 1). `Smoothable for PhaseStep` stops checking it and the mean on every sample: `ParamSmoother::tick`'s strictly-between rule already takes the target when a mean falls outside, and the values stay bit-identical. A `PhaseStep` smoother moves `trunc(rest·(target − current))` units a tick. Its last jump grows with the time constant: 0.011 Hz at 20 ms but 5.4 Hz at 10 s, so a Q0.32 state suits pitch glides. Before stage C ships it, either the documented smoothing range is bounded or the state gets a fraction (open question 1).

6. **`Double` stays where a value is prepared, never per sample.** Hz, seconds, ratios and stage lengths keep their `Double` authoring types and convert once at the owner: `PhaseStep`, `RampTime`, `StageTime`, `SmoothingTime`, or an envelope's `configure`, `gate_on` or `gate_off`. There is no widen–narrow pair between nodes or inside a tick, and no parallel `Double` implementation, precision flag or fallback. `dsp`'s current `Double` code stays the reference only until stage C replaces it; the prototypes do not ship.

## Invariants

- Render allocates nothing; a tick's result does not depend on block partition.
- A stage, ramp or glide ends on its exact end value; levels within a stage are monotone.
- PM offsets never accumulate into the phase; reset and `copy_state_from` keep their meaning. Copying an envelope's state goes on from the copied level at the destination's own rate.
- Per-sample code on Cortex-M33 calls no `__aeabi_d*` routine, uses no double-precision instruction and converts nothing to `Double`. `docs/performance/float-study/voice-codegen.py` checks this; `scripts/check-native-render-allocations.py` checks the allocations.

## Consequences

- The voice hot path runs no `Double` arithmetic per sample, but that is not enough for Sapling's gate. A STRIKE-shaped voice from these parts executes 274 instructions per sample on Cortex-M33 in an emulator, an estimated 2.7–2.9 µs: about a ninth of the 24.6 µs measured on the board for STRIKE's Double voice, until a board run confirms it, and still over 2.0 µs. The remaining cost is per-sample work in envelopes, ramps, checked conversions and the voice itself, not precision. That is a design question for #443 (control-rate envelopes and ramps for a drum voice), not a reason to revisit `Float`.
- On the JS backend each binary32 operation is a `Math.fround`: the `Float` voice is 7 % slower than the `Double` one on the host. The browser renders on wasm-gc, where it is 40 % faster. JS gets no separate numeric path.
- Phase readouts for Saw, Square, Triangle and the PolyBLEP oscillator need their own Q0.32 conversion and tests; `bandlimited_osc.mbt` was not prototyped.
- `PhaseStep::turns()` stays exact (`units / 2³²` in `Double`). Equality and ordering of steps follow the folded integer.

## Alternatives

- **Keep `Double` phase, narrowed once for a `Float` sine** (ADR-0042 as written): meets every precision criterion, but costs 0.69 µs a sine on the board against 0.33 µs. In a two-oscillator voice that difference alone is 36 % of the 2.0 µs gate.
- **binary32 phase:** fastest to write, but a 1 mHz step at 0.5 turn is lost entirely and the frequency error reaches 0.06 cent at 20 Hz.
- **Accumulated `Float` envelope** with precomputed increments: ends long stages early (0.79 % at 60 s); rejected.
- **A lookup table for the sine:** not needed; the polynomial already meets the distortion criterion with 10 `Float` operations.
- **A numeric type parameter on the processors:** no generated-code evidence calls for it; one representation per operation suffices.

## Open questions

1. A Q0.32 `PhaseStep` smoother's final jump: bound the documented smoothing time for pitch, or carry a fraction (Q32.32 or a `Float` remainder), measured on the board.
2. Generic `ParamRamp[T]`: count ticks through `Smoothable` with a weight `left·(1/N)` from one multiply, which then needs a law that `toward` is monotone in its weight, or restrict ramps to types with a difference.
3. Whether core's checked `Float::to_int` (five a sample in the prototype voice, 45 instructions) can be avoided where the range is known.

## Verification

The tests in `proto/float_voice/*_test.mbt` pass on native, wasm, wasm-gc and JS with identical recorded values. Stage C moves each passing candidate into `dsp`, runs those tests against the production types, and keeps `dsp`'s current behavior as the comparison only within the short windows the criteria allow. Before claiming a voice budget, measure the items listed in [voice.md](../performance/float-study/voice.md#board-measurements) on the board, from SRAM and flash, in the same firmware image as the `Double` parts.
