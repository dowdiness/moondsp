# The voice hot path in Float: prototypes, errors and generated code (2026-12-11)

Issue [#458](https://github.com/dowdiness/moondsp/issues/458), stages A and B. The prototypes live in [`proto/float_voice`](../../../proto/float_voice), which imports no moondsp package; `dsp` is unchanged and remains the Double baseline. Proposed decisions: [ADR-0044](../../decisions/0044-voice-hot-path-numerics.md). Inventory of every production `Double`/`Float` use: [inventory.md](inventory.md).

**Result.** A Q0.32 phase, a `Float` minimax sine and countdown ramps and envelopes meet every precision criterion below, except two domain limits each recorded as a counterexample. They allocate nothing, and on Cortex-M33 their per-sample code calls no software double routine. A STRIKE-shaped voice built from them executes 274 Cortex-M33 instructions per sample in its worst block. At the 1.47–1.56 cycles per instruction calibrated against Sapling's board times, that is an **estimated 2.7–2.9 µs per voice-sample**: against 24.6 µs measured for STRIKE's Double voice on the board, about a ninth, but **short of Sapling's 2.0 µs gate**; the ratio compares an emulator estimate for a STRIKE-shaped voice with a board measurement, and holds only until the board run. Precision is no longer the bottleneck; fixed per-sample work is (see [Board estimate](#board-estimate)). No board run has measured these parts.

## Baselines and tools

| Item | Revision |
|---|---|
| moondsp | main `3d8386a`; the hot-path arithmetic of `osc.mbt`, `ramp.mbt`, `env.mbt` and `smooth.mbt` is identical at Sapling's pinned `92fd331` (only renames differ) |
| Sapling | `1d61b1d` on `perf/strike-dsp-bench`, [board report](https://github.com/dowdiness/sapling/blob/1d61b1d1cb988a43f89de592fd87f4da5dfd8aff/docs/hardware-validation/pico2h-2026-12-11-dsp-bench-float-strike.md) |
| MoonBit | moon `0.1.20261126 (ccd306a)`, moonc `v1.0.0-rc1+3c0520448` (Sapling's board builds used rc2) |
| Arm | arm-none-eabi-gcc 13.2.1, `-mcpu=cortex-m33 -mthumb -mfloat-abi=softfp -mfpu=fpv5-sp-d16 -O3 -fwrapv -fno-strict-aliasing -ffp-contract=off` |
| Host | Linux x86-64 (WSL2), Node v24.14.1 |

## Criteria fixed before comparing

| Property | Criterion | Test |
|---|---|---|
| Slow phase | 1 mHz at 48 kHz advances 0.01 ± 1e-4 turn in 10 s, changing on every sample, both directions | `phase_test.mbt` |
| Frequency | 20 Hz–18 kHz (1/3 octave, ±) within 0.1 cent over 1 s | `phase_test.mbt` |
| Sine kernel | ≤ 3e-7 (5 ulp at 1) for Float kernels, ≤ 4e-9 for the Double polynomial, around 0, ¼, ½, ¾, 1 turn and a 2⁻¹⁶ sweep | `phase_test.mbt` |
| Distortion | waveform error against `sin` of the oscillator's own phase ≤ −100 dBc over 0.1 s at 20 Hz, 997 Hz, 18 kHz | `phase_test.mbt` |
| Phase modulation | read at phase + offset mod 1 within 1e-7 (Double poly) / 5e-7 (binary32) for offsets from 1e-9 to 3e9 turns; a non-finite offset makes only that sample NaN | `phase_test.mbt` |
| Ramp | lands on tick N exactly, monotone, between start and target, also after retargeting; ≤ 1e-6 from the line for a normalized 2²⁰-tick ramp | `ramp_test.mbt` |
| ADSR | ends each stage on its exact level after ⌈length⌉ ticks, within one tick of `Adsr`; monotone; zero-length stages pass in the same tick; retrigger from the interrupted level; ≤ 1e-6 from the line | `env_test.mbt` |
| Smoothing | weight checked once gives the production values bit for bit; Q0.32 glide ends on target, monotone, within 0.1 cent (or 0.02 Hz near 0 Hz) of the Double glide | `smooth_test.mbt` |
| Voice | Float voice within 1e-4 of a Double mirror for 10 ms after each strike, only that short window (Q0.32 rounds a frequency by up to 5.6 µHz at 48 kHz, 3.7 µHz at 32 kHz) | `voice_test.mbt` |

Two criteria were corrected after a first run, for the stated reasons: the Double-ramp comparison now scales its 1e-9 tolerance by the values' magnitude as well as the span (both implementations round relative to the values), and the smoother criterion gained the 0.02 Hz bound near 0 Hz, derived from truncation before running (1.5 units a tick, filtered: 0.016 Hz). The voice criterion was kept and failed; see [Composite voice](#composite-voice).

## Results

### Phase and PhaseStep

| Phase | 1 mHz in 10 s (start 0.5) | Worst error, 20 Hz–18 kHz | Waveform error at 20 Hz / 997 Hz / 18 kHz | Board, Sapling 1f51670 (µs per sine) |
|---|---:|---:|---:|---:|
| `Double` (`dsp`, core `sin`) | 0.0100000 | 8.1e-11 cent | −153.3 / −153.7 / −158.3 dBc | 1.881 (`osc_d_trig`) |
| `Double`, same polynomial in `Double` | 0.0100000 | 8.1e-11 cent | −153.2 / −153.6 / −158.3 dBc | 2.658 (`osc_d_poly`) |
| `Double`, narrowed once, `Float` polynomial | 0.0100000 | 8.1e-11 cent | −140.4 / −140.3 / −147.2 dBc | 0.688 (`osc_dphase_f_poly`) |
| binary32 | **0 (stalls)** | 0.060 cent at 20 Hz | −145.4 / −145.4 / −147.2 dBc | 0.360 (`osc_f_poly`) |
| **Q0.32** | 0.0099465 | 3.5e-4 cent | −145.1 / −145.0 / −147.2 dBc | 0.330 (`osc_q32_f_poly`) |

The board column is Sapling's measurement of its own equivalent parts, not of `proto/float_voice`. Q0.32 meets every criterion. Its frequency grid is `sr / 2³²` (11.2 µHz at 48 kHz): a step below half of that rounds to zero, so it cannot play frequencies under 5.6 µHz at 48 kHz, which a `Double` phase at 0.5 turn plays down to about 2.7 pHz. A binary32 phase fails the slow-phase criterion (counterexample test). Negative steps, the ±½ fold and whole-turn PM offsets need no code in Q0.32: two's-complement wrapping does them. A non-finite step computed on the audio path becomes a zero step, so the phase holds, as a graph oscillator's does at a non-finite frequency.

### Sine kernel

`sine_quarter` is a degree-9 odd minimax polynomial for `sin(2πu)`, `u` in [−¼, ¼] (Remez error 3.34e-9). `sine_of_q32` folds the Q0.32 phase in integers, so its only rounding before the polynomial is one Int-to-Float conversion. Measured error against `sin`: 2.04e-7 for `sine_of_turns` over every binary32 multiple of 2⁻²⁴ in [0, 1), and 2.04e-7 for `sine_of_q32` over 2²⁰ phases; zeros at 0 and ½ turn are exact. Neither divides, reduces a range, calls a library or allocates on any backend, unlike core `@math.sinf`, which allocates on every call on the board (3.0 µs) and is not used.

### ParamRamp

| Ramp | Tick when moving | 2²⁰-tick normalized ramp, worst distance from line |
|---|---|---:|
| `dsp` `ParamRamp` (`Double`) | 2 Int→Double, 1 Double division, `toward` (2 `is_finite`, 4 range comparisons) | not measured at this length |
| `RampDouble`: `target − left·step`, step divided per target | 1 conversion, 1 multiply, 1 subtraction | ≤ 1e-12 |
| `RampFloat`: the same in `Float` | the same in binary32 | ≤ 1e-6 |
| `Float` with the production per-tick division (test only) | — | **4.5e-4**; a 2²⁵-tick ramp does not move on its first tick, because (2²⁵−1)/2²⁵ rounds to 1 |

Both countdown ramps land exactly, stay monotone and between their ends after retargeting (quickcheck over 1 to 2²⁰ ticks). `RampDouble` tracks the production ramp within 1e-9 of its values' magnitude. The Float countdown's bound holds while 1/N exceeds about three binary32 rounding steps, about 2²² ticks (87 s at 48 kHz); longer ramps were not tested.

### ADSR

| Envelope | Per-tick work | 60 s decay at 32 kHz (1,920,000 exact) |
|---|---|---:|
| `dsp` `Adsr` | 1 Double division per active tick, accumulated level | 1,920,000 ticks |
| `AdsrDouble`: increments divided on change | accumulated level | identical bits to `Adsr` (quickcheck over random events) |
| `AdsrFloat`: the same in `Float` | accumulated binary32 level | **1,904,915 ticks** (0.79 % early) |
| **`AdsrCount`**: `from + k·step`, ⌈length⌉ ticks fixed at stage start | 1 conversion, 1 multiply-add, 1 comparison | 1,920,000 ticks, ends on 0, ≤ 1e-6 from the line |

`AdsrCount` computes a stage's tick count in `Double` when the stage or its parameters change (`configure`, `gate_on`, `gate_off`, `copy_state_from`), never in `tick`; counts beyond 2³¹ − 1 ticks (12.4 h at 48 kHz) saturate. It ends every stage on the exact ⌈length⌉ tick. `Adsr` sometimes takes one more: for a 3 ms attack at 48 kHz, exactly 144 samples, its accumulated 1/144 is still below 1 after 144 ticks and reaches it on tick 145.

### PhaseStep smoothing

`StepSmootherDouble` checks the weight once, in `Keep`, and drops `Smoothable for PhaseStep`'s per-sample `is_finite` and clamps: `ParamSmoother::tick`'s strictly-between rule already sends a mean outside the two values to the target, so every value matches `dsp` bit for bit (quickcheck). `StepSmootherQ32` moves `trunc(rest·(target − current))` units a tick with `rest = 1 − keep` rounded once, keeping `dsp`'s strictly-between rule, so a move that would reach or pass the target takes it; a glide wider than half a turn per sample moves in `Float` from the current value. It ends on its target, stays monotone and within 0.1 cent of the Double glide, and a near-zero time lands on the first tick even across the full step range. Its last jump is below `1/rest` units: 0.011 Hz for a 20 ms glide at 48 kHz, but **5.4 Hz for a 10 s glide** (measured). Long smoothing needs wider state than Q0.32 (ADR-0044).

### Effects separated

| Change, alone | Error effect | Cost effect on the board |
|---|---|---|
| Sine approximation (Double phase, Double polynomial vs core `sin`) | waveform error −153.7 → −153.6 dBc (both limited by Float output) | 1.881 → 2.658 µs: a Double polynomial in MoonBit is slower than the Pico SDK `sin` |
| Precision of the sine (Double → Float polynomial, Double phase) | −153.6 → −140.3 dBc | 2.658 → 0.688 µs |
| Phase representation (Double → Q0.32, Float polynomial) | −140.3 → −145.0 dBc; frequency error 8e-11 → 3.5e-4 cent | 0.688 → 0.330 µs |
| Ramp algorithm (per-tick division → countdown), Double | ≤ 1e-9 of magnitude from `dsp` | not measured |
| Envelope algorithm (per-tick division → precomputed), Double | none: identical bits | not measured |
| Envelope precision (Double → Float, accumulated) | 60 s decay ends 0.79 % early | not measured |
| Envelope algorithm (accumulated → counted), Float | ends exactly; one tick earlier than `Adsr` where its accumulation runs over | not measured |
| Smoother validation (per sample → once), Double | none: identical bits | not measured |

### Composite voice

`HitVoice` has the per-sample work of Sapling's STRIKE voice: six ramps, three envelopes, two Q0.32 sines with PM, two `Float`-to-Q0.32 step conversions and a `Float` drive curve. After each strike it was compared with a Double mirror built from `dsp`'s `Oscillator`, `ParamRamp`, `Adsr` and `PhaseStep` (`mirror_test.mbt`). With stage lengths that `Adsr` reaches exactly (powers of two in samples), the largest differences over 10 ms after strikes from silence, while ringing, and back were −119.5, −114.5 and −105.2 dBFS, within the −80 dBFS criterion. With STRIKE's 3 ms attack they were −58.5, −64.5 and **−33.0 dBFS**, failing it. This is not precision: `Adsr` reaches 1 a tick late (above). In the first two windows the depth envelope lags one tick, and phase modulation scales that into the carrier. The third comes from the pitch-drop envelope, whose 144-sample attack (when restruck while ringing) also ends a tick apart; that shifts the carrier's pitch curve and leaves a lasting phase offset. Without a pitch drop the third window measures −103.6 dBFS. The criterion is kept for exact lengths; the stage-timing change is an intended behavior change that stage C must state and test (ADR-0044). Rendering in blocks of 1, 64 or 256 samples gives identical samples.

## Generated code

[`voice-codegen.py`](voice-codegen.py) builds `scripts/native_render_allocations` (prototypes and `dsp`'s Double parts in one program) for Cortex-M33 with `-fno-inline`, so each function keeps its body, and builds [`voice-probe.mbt.txt`](voice-probe.mbt.txt) against a copy of the package on wasm-gc and JS. It fails on any software double call, double instruction, conversion to double or allocation in the candidates' per-sample functions; it passes. Selected rows:

| Cortex-M33 function | Instructions | Library calls |
|---|---:|---|
| `HitVoice::tick` | 83 | own parts only |
| `OscQ32::tick_sine` + `sine_of_q32` + `sine_quarter` | 33 + 13 + 24 | none |
| `StepQ32::from_turns_float` | 33 | core `Float::floor`, `Float::to_int` (MoonBit code) |
| `RampFloat::tick`; `AdsrCount::tick` + `move_to` | 21; 9 + 24 | none |
| `dsp` `Adsr::tick` | 161 | `__aeabi_ddiv`×3, `__aeabi_dcmple`×7, `__aeabi_dsub`×3, `__aeabi_d2f`×3, … |
| `dsp` `ParamRamp[PhaseStep]::tick` | 45 | `__aeabi_i2d`×2, `__aeabi_ddiv`, `toward` (`is_finite`×2, 9 more double calls) |
| `dsp` `trig::sine_of_turns` | 15 | `__aeabi_dmul`, `__aeabi_dadd`, `sin` |

- **Native C**: `float` fields and arithmetic; `-ffp-contract=off` keeps separate `vmul`/`vadd`. The `softfp` ABI moves every `Float` argument and result between core and FPU registers at a non-inlined call (42 `vmov` per voice-sample).
- **wasm-gc**: only `f32` arithmetic in the candidates, no `f64` operation, no `f64.promote_f32`/`f32.demote_f64`, no `struct.new`/`array.new`. moonc inlines some small functions; `offset_units`' `UInt?` is an `i64`, not a box.
- **JS**: each binary32 operation is wrapped in `Math.fround` (e.g. 15 in `sine_quarter`), with no allocation. The probe printed the same sum, 15660.767, on native, wasm-gc and JS, and every test (including the recorded measurements) passes on native, wasm, wasm-gc and JS: rounding agrees. Performance does not (below).

## Host timings

`moon bench` on the shared host, µs per 256 calls, mean of 10 batches; these do not predict a Cortex-M33 without a double-precision FPU.

| Part | native | wasm-gc | JS |
|---|---:|---:|---:|
| sine, `dsp` `Oscillator` | 4.81 | 5.66 | 6.14 |
| sine, Q0.32 | 2.27 | 2.25 | 4.67 |
| sine, binary32 phase | 2.45 | 3.34 | 10.97 |
| PM pair, `dsp` (with `scale` per sample) | 14.13 | 11.19 | 13.95 |
| PM pair, Q0.32 | 4.50 | 5.79 | **20.73** |
| ramp moving, `dsp` / Float countdown | 2.01 / 1.89 | 3.60 / 2.06 | 2.66 / 3.06 |
| ADSR decaying, `dsp` / counted | 2.10 / 2.13 | 3.06 / 2.58 | 3.28 / 3.72 |
| smoother gliding, `dsp` / Q0.32 (rerun after restoring the strictly-between rule) | 3.20 / 2.59 | 3.78 / **4.94** | 3.53 / 3.32 |
| voice struck every block, Double mirror / Float | 14.98 / 8.13 | 24.92 / 14.94 | 32.08 / **34.22** |

The Q0.32 smoother is slower than `dsp`'s on wasm-gc in this run; not investigated. On JS the Float voice is 7 % slower than the Double mirror and the Q0.32 PM pair 49 % slower than `dsp`'s, because of `Math.fround` and unsigned-integer coercions. The browser renders on wasm-gc, where the Float voice is 40 % faster; the JS backend does not render audio today.

## Board estimate

[`voice-m33-count.py`](voice-m33-count.py) compiles [`voice-m33-count.mbt.txt`](voice-m33-count.mbt.txt) as Sapling's firmware is compiled (`-O3`, inlining on), runs it in the Unicorn emulator, and counts executed instructions. It also runs Sapling's own `float_mul_add`, `float_sin_poly` and `osc_q32_f_poly` through closures as Sapling's harness does, to convert instructions to cycles with the board times Sapling measured for them.

| Calibration part | Instructions per call, less empty call | Board µs per call | Cycles per instruction at 150 MHz |
|---|---:|---:|---:|
| `float_mul_add` | 7.0 | 0.073 | 1.56 |
| `float_sin_poly` | 32.5 | 0.333 | 1.54 |
| `osc_q32_f_poly` | 33.7 | 0.330 | 1.47 |

| Prototype voice at 32 kHz | Instructions per sample | Estimate, µs per sample |
|---|---:|---:|
| Struck every block, alternating tunings, worst block (strike included) | 273.9 | 2.68–2.86 |
| Never struck | 221.5–222.7 | 2.17–2.32 |
| Sapling gate, STRIKE struck every block, slowest block ÷ 256 (SRAM, measured, Double) | — | 24.6 |

The gate is **2.0 µs** (target 1.0): on this estimate the parts reach 2.7–2.9 µs, about a ninth of the Double voice's measured 24.6 µs (estimate against measurement) but 35–43 % over the gate. The estimate assumes the calibration parts' cycles per instruction hold for the voice; branches, loads and `softfp` register moves are a larger share of the voice, so the board may differ in either direction. The strike's `Double` setup ran libgcc in the emulator; on the board the Pico SDK's routines run it. Where the instructions go, per sample of the worst block, counted function by function in a build without inlining (379 in all; inlining removes about a third of that, mostly calls and `softfp` moves):

| Part | Instructions per sample |
|---|---:|
| `HitVoice::tick` itself: blends, PM depth, drive curve with one `vdiv` | 70 |
| three `AdsrCount` envelopes | 66 |
| six ramps | 61 |
| two sine readouts (`sine_of_q32`, `sine_quarter`) | 56 |
| `Float::to_int`, five checked conversions | 45 |
| two `OscQ32::tick_sine` calls | 31 |
| two `StepQ32::from_turns_float` calls | 26 |
| PM offset conversion, `render` loop | 24 |

Each `Float::to_int` compares NaN and both bounds before the C cast (core `float/to_int.mbt`, toolchain above), though `vcvt` already saturates and takes NaN to 0 on this core. The idle voice still costs 81 % of a struck one. Next experiments, in order: a conversion without the redundant checks, envelopes and ramps updated at control rate for a drum voice (#443 question 4), then fewer per-sample stages. None of them needs `Double`.

For #327's target (four PM voices at 48 kHz, worst block ≤ 70 % including control and conversion): four of these voices take an estimated 2.7–2.9 ms of the 5.33 ms block (51–55 %); with #443's 182 µs conversion, 54–58 % before `control`. A chord voice (two sines, one smoother, one envelope) does less work per sample than this drum voice. This is an estimate, not a board result.

## Board measurements

All **unmeasured**. To run them, copy `proto/float_voice/*.mbt` except `*_test.mbt` into Sapling's `examples/knob_synth/float_voice/` with a `moon.pkg` importing `moonbitlang/core/float` and `moonbitlang/core/math`, add `"dowdiness/sapling-knob-synth/float_voice"` to `dsp_bench_pico2h_backend/moon.pkg`, append [`voice-sapling-parts.mbt.txt`](voice-sapling-parts.mbt.txt) to its `main.mbt`, and wire it into `round()` as that file's header says (in `main_wbtest.mbt` the counts become 41 parts and 11 renderers). This needs no moondsp update in Sapling: the Double parts already in the bench run the same arithmetic as main. Its host test passes at Sapling `1d61b1d` with these steps. Build from SRAM (`-DSAPLING_COPY_TO_RAM=ON`) and from flash, in the same UF2 as the Double parts.

| Measurement | Bench name | Compare with |
|---|---|---|
| Gate: STRIKE-shaped prototype voice struck every block, alternating Kick and Snare, slowest block ÷ 256 and mean, 32 kHz, SRAM and flash | `fv_strike_voice_struck` | `strike_voice_struck` |
| Idle, ringing (60 s, no drop) and restruck voices | `fv_strike_voice_{idle,ringing,restruck}` | `strike_voice_{idle,ringing,restruck}` |
| Four prototype voices per 256-frame block at 48 kHz and 32 kHz, mean and slowest | `fv_hit_voices=4 rate=…` | `timbre=B tones=4`, 5,333 µs and 8,000 µs deadlines |
| Sine per phase representation | `fv_osc_{double_poly,double_narrow,float,q32}` | `osc_d_trig`, `osc_*_poly` |
| PM pair in Q0.32 | `fv_pm_pair_q32` | `osc_pm_pair` |
| Audio-path step conversion | `fv_step_from_float` | `step_scale` |
| Moving ramp, Double and Float countdown | `fv_ramp_{double,float}_moving` | none on the board yet (#450) |
| Decaying envelope: precomputed Double and Float, counted | `fv_adsr_{double,float,count}_decaying` | `adsr_decaying` |
| Sustaining counted envelope | `fv_adsr_count_sustain` | `adsr_sustain` |
| Gliding smoother, Double checked once and Q0.32 | `fv_smoother_{double,q32}_gliding` | `smoother_gliding` |
| Allocations per call of every `fv_` part (expected 0) | all | — |
| Code size of the firmware with and without the parts | linker map | — |

Not covered: the ESP32-S3, DMA underruns and `convert` in a playing firmware, and a listening comparison.

## Reproduction

```sh
NEW_MOON_MOD=0 moon test proto/float_voice --target all
NEW_MOON_MOD=0 moon bench --target native -p dowdiness/moondsp/proto/float_voice   # also wasm-gc, js
python3 scripts/check-native-render-allocations.py
python3 docs/performance/float-study/voice-codegen.py
uv run --with unicorn --with pyelftools --with capstone docs/performance/float-study/voice-m33-count.py
```
