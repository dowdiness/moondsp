# Which DSP values should use Float? (2026-12-08)

Use `Float` for audio samples and signals between nodes. Oscillator phase, recursive filters, fractional sample positions and clocks have different precision requirements. The clearest benefit is a smaller buffer payload on native and Wasm targets. Narrowing only the lanes of a compiled graph did not consistently improve speed; narrowing oscillator state in a separate experiment stopped a slow modulation altogether.

The study used [moondsp `7c7fcc0`](https://github.com/dowdiness/moondsp/tree/7c7fcc048b4fba4728d2f048d88113ce71bf2ae8), [Sapling `d2e4191`](https://github.com/dowdiness/sapling/tree/d2e41918327f68248c4442d17a2a9043df99bcd5) and [moonbit-esp32s3 `d3c59b7`](https://github.com/dowdiness/moonbit-esp32s3/tree/d3c59b7199a6f522bebfd76ace1e3ad8f8b51e21). Each checkout matched its origin HEAD at the time of the study. Sapling and moonbit-esp32s3 pinned moondsp at `1e31f60` and `0b9f2c3`, respectively. Those revisions differ from both the study baseline and the historical board measurements. This study changes no production code.

| Question | Evidence or proposal |
|---|---|
| Which types change, and which stay? | [Decisions by processor: types, rationale, tradeoffs, tests and confidence](types.md) |
| What can callers rely on? | [ADR-0042: Float DSP signals with precision-specific state](../../decisions/0042-float-dsp-signals.md) |
| How do other systems handle these choices? | [12 DSP library families across 11 domains, with primary sources](libraries.md); [boards, hosts, Rust and Mooncakes](platforms.md) |
| What does the compiled code do? | [Generated code on four MoonBit targets](backend/README.md); [four arithmetic models and baseline data](bench/README.md); compiled-graph results below |
| Where is each `Double` and `Float` used today? | [Inventory by role: signal, state, coefficient, physical parameter, time, host and codec](inventory.md) |
| Can the voice hot path drop `Double`? | [Q0.32 phase, Float sine, counted ramps, envelopes and glide: criteria, errors, generated code, board estimate and Pico 2 H times (2026-12-11)](voice.md); [a STRIKE-shaped voice from `dsp`'s parts after #458 stage C: generated code, emulator count and Pico 2 H times (2026-12-13)](voice-dsp.md); [ADR-0044 (accepted)](../../decisions/0044-voice-hot-path-numerics.md) |
| What would justify shipping a change? | [Issue drafts, dependencies, related PRs and proposed per-algorithm acceptance criteria](migration.md); outstanding measurements below |

## Narrower graph lanes changed the waveform slightly; timing varied between runs

We built the two-operator PM patch from `graph/graph_benchmark.mbt` with `Dsp::compile` twice: once unchanged, and once with `AudioBuffer.data` stored as `FixedArray[Float]`. The patch scales a 660 Hz modulator by 0.3, adds it to the read phase of a 220 Hz carrier, then mixes the modulation signal into the output. Every lane store rounds in the experimental build. Both builds still calculate phase and waveform in `Double`. The experimental `adopt` must copy a `Double` array instead of sharing it; the timed loop does not use it, and we do not propose that change to the public API.

| Target (shared Linux x86-64 host, 48 kHz, 128 frames) | Double baseline, µs/block | Float lanes, Double arithmetic, µs/block |
|---|---:|---:|
| MoonBit native | 4.15 | 3.90 |
| JS (Node, outside AudioWorklet) | 8.04 | 7.96 |
| Wasm-GC (`moon bench`, outside AudioWorklet) | 5.16 | 5.13 |

Each entry is the mean of ten batches. A separate native run reversed the order: 3.92 µs for the baseline and 4.19 µs for Float lanes. This small graph fits in cache, ran in a fixed order and shared its host; the difference does not establish a speedup. In another native run, `size` reported 682093 vs. 682045 bytes of text for the graph test executable, with identical data and BSS sizes. Those figures include the test harness and say nothing about firmware flash savings. The [timing record](pm-timing.txt) covers 64/128/256-frame blocks on three targets, self-PM, an unmodulated control and direct composition. Its minima and maxima describe batch means, not individual callback deadlines.

Over 2048 samples the Float lanes differed from the Double baseline by 4.20346×10⁻⁸ RMS and 1.65078×10⁻⁷ peak absolute error (SNR 144.91 dB). As an independent reference, we calculated the waveform directly from sample index `n`: `m = 0.3·sin(2π·660n/48000)` and `y = sin(2π·(220n/48000 + m)) + m`. Native RMS error against this waveform was 1.76×10⁻¹³ for the baseline and 4.20×10⁻⁸ for Float lanes. This measures one short patch; it establishes neither audibility nor long-term drift nor engine-wide SNR. [Both native waveforms (gzipped CSV)](pm-native.csv.gz) are available for comparison.

To reproduce the comparison, run from a checkout containing the pinned commit and matching `.mooncakes` dependencies, with Bash, GNU sed, Python 3 and the [recorded MoonBit toolchain](backend/README.md). [graph-ab.sh](graph-ab.sh) extracts `git archive` into fresh temporary directories and leaves the checkout untouched. Append the [static PM benchmark](static-pm.mbt.txt) **once to the unmodified DSP copy** to compare its first block with the compiled graph and time both without setup.

```sh
bash docs/performance/float-study/graph-ab.sh native  # or js / wasm-gc
# Set RUN to the absolute Results path printed above.
cat docs/performance/float-study/static-pm.mbt.txt >> "$RUN/double/graph/graph_benchmark.mbt"
NEW_MOON_MOD=0 moon -C "$RUN/double" bench graph/graph_benchmark.mbt --target native --release -i 29
python3 docs/performance/float-study/poles.py
```

At 48 kHz with 256-frame blocks, direct composition took 5.46 µs/block and the graph took 7.59 µs/block. We also compared the signals at 22.05, 44.1 and 96 kHz. Direct composition can precompute constant-frequency steps; the graph has audio-rate frequency lanes and node boundaries. Dispatch alone cannot explain the difference from these measurements.

## State and time need their own precision budgets

- Oscillator phase: starting at 0.5 turns, a 1 mHz oscillator at 48 kHz should reach 0.51 turns after ten seconds. In the [four arithmetic models](bench/README.md), f32 stayed at 0.5, Q0.32 reached 0.509947 and Double reached 0.51. A bounded `Double` addition like `dsp`'s before #458 stage C2 can lose a step smaller than half the local spacing; since C2 the phase is Q0.32 ([ADR-0044](../../decisions/0044-voice-hot-path-numerics.md)). At eight voices, 48 kHz and 128 frames, the same model took 94.94 ns/frame with f64, 67.78 with f32, 104.54 with Float signals and Double state, and 77.12 with fixed-point phase and Float signals. Its one-pole low-pass filter and exponential envelope do not benchmark moondsp's biquad or linear ADSR.
- Biquad coefficients: [poles.py](poles.py) independently computes the normalization used by [`Biquad::update` and `tick`](../../../dsp/filter.mbt). At 48 kHz, 1 Hz cutoff and Q = 10, the denominator evaluated at +1 (`1+a1+a2`) is 1.71346×10⁻⁸ in Double. Rounding only the coefficients to binary32 makes it **exactly zero**, placing a pole at +1. At 23999 Hz a pole reaches −1; at 1 kHz and Q = 10⁷, `1−a2 = 0`. Neither designing the coefficients in Double nor keeping Double state fixes the rounded denominator. This is a calculation on the poles; it does not show that every input diverges. Even Double cannot guarantee an ideal response at every positive cutoff in the current broad parameter domain.
- Sample positions: `SampleStore.memory` already holds Float PCM. [`SamplePlayer::tick`](../../../dsp/sample_player.mbt) splits a Double position into an index and a fraction and widens the sample value to Double. A Float output could skip that widening for an integer-position read. The cursor itself has a different constraint: at 2²⁴ samples (about 5 min 50 s at 48 kHz), adding one to a Float position can leave it unchanged. Neither this position, the transport's `Int64`, nor the pattern's `Rational` should inherit the PCM width.
- Parameter trajectories: `ParamSmoother::tick` selected the target if rounding prevented progress, and `ParamRamp::tick` reached the endpoint using an integer countdown; since #458 stage C3 they are [`StepSmoother`](../../../dsp/smooth.mbt) and [`Ramp`](../../../dsp/ramp.mbt) ([ADR-0044](../../decisions/0044-voice-hot-path-numerics.md)). Testing only the final value misses an early jump in the smoother or a plateau in the ramp. The [earlier moving/resting timings](../2026-09-20-dsp-and-authoring-summary.md) did not compare precisions.

## Rounding reverb history preserved the measured decay at four endpoints

At 48 kHz, replacing only the comb and allpass history with Float changed the fitted broadband decay time by less than 0.8 µs in these four native renders. The comparison is against the Double-history implementation. The configured T60 describes low-frequency decay; increasing damping can shorten the measured broadband decay in both implementations.

| Configured T60 (s) | Damping | Double history, fitted T60 (s) | Float history, fitted T60 (s) |
|---:|---:|---:|---:|
| 0.2 | 0 | 0.2155218610 | 0.2155218617 |
| 0.2 | 0.95 | 0.1560050454 | 0.1560050452 |
| 20 | 0 | 20.0246715415 | 20.0246707738 |
| 20 | 0.95 | 14.9527123924 | 14.9527124083 |

From the repository root, run `bash docs/performance/float-study/reverb-decay.sh` with Bash, Python 3.10+, a native MoonBit toolchain (measured with moon `0.1.20261117` on Linux x86-64), populated `.mooncakes`, and commit `da87499078870972512d95b417409ec044f01fa4` available locally. The [script](reverb-decay.sh) extracts that baseline, renders it in release mode, then copies `dsp/reverb.mbt` from commit `5ea51093d3b55c3be16abaa3e5c5587e98e975d0` into the extracted tree and repeats the render. It prints the location of both raw block-energy logs and leaves the working tree untouched.

The reported T60 extrapolates the −5 to −35 dB slope of the backward-integrated stereo impulse response. Forward energy also decreased across six equal-duration windows in every render; shorter fluctuations can occur within those windows.

These runs did not test near-endpoint settings, tiny inputs around the flush threshold, other sample rates, or embedded timing. They do not establish perceptual equivalence.

## Matching sample types does not guarantee zero-copy exchange

The proposed caller contract is to process sequential Float samples per channel and fill prepared capacity without allocating during render. `AudioBuffer` copy construction, shared storage through `adopt`, and read-only `BufferView` access are distinct operations. In a [Wasm-GC SampleStore copy benchmark](../2026-11-24-sample-copy.md), 480000 JS-to-Wasm calls took 2.6–3.3 ms warm even though both sides already used f32. The experimental JS `AudioBuffer::filled` emitted the equivalent of `new Array(size).fill(Math.fround(init))`; changing the element type did not produce a `Float32Array`.

Do not retain or free a C/C++ `float*`, a Rust exclusive `&mut [f32]`, or a CLAP channel pointer as a MoonBit-managed array. Borrow only after establishing the format, element width, frame count, stride, alignment, aliasing, write permissions, callback lifetime and address stability under GC. Otherwise copy once into preallocated host-layer storage and perform any interleaving, PCM16 saturation or widening in the same loop. Inspecting native array layout does not establish ownership.

Rust [Rodio `Sample`](https://github.com/RustAudio/rodio/blob/685e05765c2aff8fbb51e32cda5b18428d09ffbe/src/common.rs#L20-L50) defaults to f32 and supports f64 through the `64bit` feature. The MoonBit port's `Double?` is a different contract. The [offline codec](../../../codec/wav/pkg.generated.mbti) should retain the width of WAV `IeeeF64` and every bit of PCM32; perform lossy conversion only when importing into the graph.

## Measurements still needed before shipping

1. Compare the current engine on RP2350 and ESP32-S3 using the [board records and reproduction procedures](platforms.md). For the voice hot path, [voice.md](voice.md#board-measurements) has since measured the prototypes on the RP2350 and separated phase representation from sine approximation, and [voice-dsp.md](voice-dsp.md#board-measurements) a STRIKE-shaped voice from `dsp`'s parts after #458 stage C; the ESP32-S3, PCM conversion in a playing firmware and DMA underruns remain open. An earlier RP2350 build took 8040 µs per 256 frames for four resting PM voices, beyond the 5333 µs deadline at 48 kHz. An ESP32-S3 ninth-degree polynomial experiment measured 7.28 vs. 0.48 µs/sample in favor of Float, but a separate `@math.sinf` benchmark on the same board allocated about 240000 times in the loop. Vary phase precision, sine approximation and PCM conversion independently. The original study used no boards; practical voice counts after migration remain unknown.
2. Measure deadlines, energy and code size separately. Add/multiply throughput on one CPU does not predict dependent division, square root or library sine latency. Record native Arm instructions, linked math functions, SIMD use and ring placement in SRAM or external RAM. At 1/2/4/8 voices, record per-block render/control/conversion times, timing variation, DMA underruns, maxima, p99 and missed deadlines. An observed maximum is not a worst-case execution-time proof. At matched clocks, audio load and I/O, integrate supply current and report energy per frame and the difference from idle. Per-operation cycle counts and power savings are unknown across boards.
3. Test long high-Q impulse responses, feedback tails, the slowest LFO, modulation spurs, callback timing at tiny and subnormal signal levels, AudioWorklet GC and underruns, and buffer lifetimes in a real CLAP host. Report level-matched blind listening separately from analytical results. Defer broader use of lower-precision state and math functions until a candidate passes the [per-algorithm acceptance criteria](migration.md).
