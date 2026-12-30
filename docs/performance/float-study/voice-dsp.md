# The voice hot path from `dsp`'s parts: generated code, emulator count and board times (2026-12-13)

Issue [#458](https://github.com/dowdiness/moondsp/issues/458), stage C4. Stages C1–C3 moved every candidate of the [prototype study](voice.md) into `dsp` but `OneShot`, whose place in a struck voice an `Adsr` with sustain 0 takes ([ADR-0044](../../decisions/0044-voice-hot-path-numerics.md) decision 4). Stage C4 deleted the prototypes and pointed every measurement at `dsp`: a STRIKE-shaped voice built from `dsp`'s parts, [`scripts/float_study/hit_voice`](../../../scripts/float_study/hit_voice/hit_voice.mbt), stands where the prototype `HitVoice` stood.

**Result.** On the Pico 2 H a STRIKE-shaped voice from `dsp`'s parts takes **2.083 µs per voice-sample in its slowest block from SRAM and 2.131 µs from flash**, struck every block. That still **fails Sapling's 2.0 µs gate**, by 4.2 % and 6.6 %; the prototype voice took 2.118 µs and 2.236 µs in its own image. STRIKE's Double voice in the same firmware image takes 24.60 µs from SRAM, 11.8 times as long, and 32.11 µs from flash. Four such voices struck every block take 2,244 µs per 256-frame block at 48 kHz from SRAM, 42 % of the block's 5,333 µs. That leaves 28 points of #327's 70 % for control and conversion, which were not measured. Every timed `dsp_` part and renderer allocates nothing and calls no software double routine.

## The voice

`HitVoice` keeps the prototype's per-sample work with `dsp`'s parts: six `Ramp`s (four unfolded steps in `Float` turns, the drive and the peak depth), three `Adsr`s that rise over the attack and decay to 0 with sustain 0 and an instant release, two `Oscillator` sines whose steps come from `PhaseStep::of_float_turns` every sample, and a `Float` drive curve. It strikes as STRIKE's voice does (Sapling `instruments/strike/voice` at `63611e3`): from silence, pitch and drive move at once and a pitch drop starts at its peak (an instant attack); otherwise they glide and the drop rises over the attack from where it is. Where the prototype's `OneShot` went idle after its decay, an `Adsr` rests in `Sustain` at 0; the voice then reads the carrier with an offset of 0, which plays the same samples.

`Adsr::configure` (since #615 the private `reshape` the setters call) restarted a ringing envelope's present stage when that stage's length changed, so in the code measured here every strike reshaped each envelope with a decay of one sample, gated it, then set the decay ([since the board run](#since-the-board-run): `Adsr::gate_on_with`). Configuring first would end a ringing level at 0 before the attack when the new decay takes no samples; gating first would start the attack with the previous strike's attack (instant after a drop struck from silence). A first board image of this stage configured first; it took 2.075 µs from SRAM and 2.150 µs from flash, with STRIKE's Double voice at 41.43 µs from flash in that image ([logs at `cb304ed2`](https://github.com/dowdiness/moondsp/tree/cb304ed2fedb26b0a0a182429e59d0726e36d058/docs/performance/float-study/board)).

Its tests check that blocks of any sizes play what single ticks play, every sample finite and within ±1; that a strike from silence sounds the same whatever the voice was built with or struck with before; and, reading the envelopes, that a strike while ringing starts an attack from the level each envelope is at, even when the new decay takes no samples or the drop was last struck from silence with an instant attack. They do not check the attack's length. No test compares its output with STRIKE's Double voice, which the deleted study did ([`voice_test.mbt` at `f4379f99`](https://github.com/dowdiness/moondsp/blob/f4379f99cb3852735507d6803bc05166ddee562a/proto/float_voice/study/voice_test.mbt)).

## Baselines and tools

| Item | Revision |
|---|---|
| moondsp | `dsp`, `trig` and `pitch` at `f4379f99`, unchanged by stage C4, copied into Sapling as `instruments/voice_dsp`; the voice and parts at `c79ef48c` (stage C4's last commit) |
| Sapling | `38ac873` (`perf/strike-dsp-bench`), whose own parts and Double STRIKE voice use moondsp `92fd331`, the revision of the [prototype run](voice.md#board-measurements) |
| Board | Pico 2 H, RP2350 at 150 MHz; Pico SDK 2.1.1, picotool 2.1.1, `-DPICO_BOARD=pico2 -DCMAKE_BUILD_TYPE=Release` |
| MoonBit | moon `0.1.20261126 (ccd306a)`, moonc `v1.0.0-rc1+3c0520448`, for the firmware and every host figure (Sapling's own board builds used rc2) |
| Arm GNU toolchain | `arm-none-eabi-gcc` 13.2.1 20231009 |
| Host | Linux x86-64 (WSL2), Node v24.14.1 |

## Generated code and allocations

[`voice-codegen.py`](voice-codegen.py) follows calls from `dsp`'s roots (`Adsr`'s tick and gates, and since #615 its setters in place of `configure`; `Oscillator`'s sine and waveform reads with and without an offset; `units_of_turns`; the PolyBLEP oscillator's reads, which since #841 are `Oscillator`'s own; `StepSmoother::tick`; `Ramp::tick` and `set_target`) and from `HitVoice::tick`, `render` and `strike`. On Cortex-M33 no reached function uses a double-precision instruction or calls a software double routine; on wasm-gc none has an `f64` operation, conversion or allocation; on JS no reached function has an allocation pattern. Since stage C4 the wasm-gc and JS probe drives `dsp`'s parts too, so every root is checked on all three; native, wasm-gc and JS printed the same sum at `c79ef48c` (16949.18). `HitVoice::tick` is 79 Cortex-M33 instructions without inlining and calls `Ramp::tick` ×6, `Adsr::tick` ×3, `PhaseStep::of_float_turns` ×2, `Oscillator::tick_sine` ×2 and `tick_sine_offset` ×1 (both sine reads appear because the voice takes one or the other). [`check-native-render-allocations.py`](../../../scripts/check-native-render-allocations.py) audits `HitVoice` beside `dsp`'s parts: no reached call allocates.

In the firmware, the timed `dsp_` closures and everything they reach call neither `__aeabi_d*` nor the counted allocator, in both ELFs (`arm-none-eabi-objdump -d`); Double and allocation remain only in setup (tunings, voice and renderer construction).

## Board measurements

Measured 2026-12-13, eight full rounds from SRAM and three from flash, one firmware image each. Each `dsp_` part's `us_per_call` agrees across rounds within 0.0009 µs from SRAM and 0.0008 µs from flash; its slowest block within about 1 µs and 3 µs. Logs, saved by the owner from the terminal: [SRAM](board/2026-12-13-voice-dsp-sram-7b6adb4a.txt), [flash](board/2026-12-13-voice-dsp-flash-cce5b39e.txt). Figures below are the largest over the rounds.

| UF2 | Code | text | SHA-256 |
|---|---|---:|---|
| `bench-c4b-sram.uf2` | SRAM (`-DSAPLING_COPY_TO_RAM=ON`) | 165,020 B | `7b6adb4a93387532794e50cce1a4074f717ab713e116e623e0b6a6e8c46e4ebd` |
| `bench-c4b-flash.uf2` | flash, XIP | 165,156 B | `cce5b39e6b0cedd09f597537bb5a336578de07867bc81a8e0a587964aa2d642b` |

| Voice at 32 kHz, µs per sample: mean / slowest block ÷ 256 | STRIKE's Double voice, SRAM | `dsp` voice, SRAM | Prototype, SRAM (2026-12-12) | STRIKE's Double voice, flash | `dsp` voice, flash | Prototype, flash (2026-12-12) |
|---|---:|---:|---:|---:|---:|---:|
| **Struck every block, alternating Kick and Snare (gate)** | 24.44 / 24.60 | 2.075 / **2.083** | 2.083 / 2.118 | 31.64 / 32.11 | 2.050 / **2.131** | 2.069 / 2.236 |
| Restruck with one tuning | 20.99 / 21.05 | 1.974 / 1.982 | 1.957 / 1.966 | 28.13 / 28.75 | 1.954 / 2.030 | 1.950 / 2.060 |
| Ringing (60 s, no drop) | 19.73 / 19.78 | 1.779 / 1.790 | 1.745 / 1.759 | 26.67 / 27.11 | 1.759 / 1.869 | 1.752 / 1.841 |
| Never struck | 17.07 / 17.08 | 1.393 / 1.407 | 1.538 / 1.548 | 19.46 / 19.88 | 1.387 / 1.526 | 1.546 / 1.700 |

The prototype columns come from another image ([2026-12-12](voice.md#board-measurements)), so the differences mix code and placement. From flash, STRIKE's unchanged Double voice took 32.11 µs here, 24.93 µs in the prototype's image and 41.43 µs in this stage's first image: placement alone moves flash figures by as much as [Sapling's report](https://github.com/dowdiness/sapling/blob/38ac873b64dd84a333ef768b50a6c5a1b9f93fc4/instruments/README.md#dsp-benchmark) saw (8–42 %) or more, so the SRAM column is the comparison.

| Part, µs per call (SRAM / flash) | Sapling's part on `92fd331` | `dsp` part | Prototype part (2026-12-12) |
|---|---:|---:|---:|
| Sine, 48 kHz | 2.399 / 2.419 (`osc_sine`) | 0.267 / 0.260 (`dsp_osc_sine`) | 0.273 / 0.274 |
| PM pair, modulator step converted every sample | 6.044 / 6.106 (`osc_pm_pair`) | 0.756 / 0.757 (`dsp_pm_pair`) | 0.905 / 0.898 |
| Step on the audio path | 0.593 / 0.588 (`step_scale`) | 0.227 / 0.213 (`dsp_step_from_float`) | 0.167 / 0.160 |
| Moving ramp | none | 0.189 / 0.182 (`dsp_ramp_moving`) | 0.181 / 0.175 |
| Decaying envelope, 32 kHz | 1.381 / 1.401 (`adsr_decaying`) | 0.231 / 0.224 (`dsp_adsr_decaying`) | 0.256 / 0.237 |
| Sustaining envelope | 0.400 / 0.427 (`adsr_sustain`) | 0.100 / 0.093 (`dsp_adsr_sustain`) | 0.133 / 0.127 |
| Glide | 3.644 / 3.624 (`smoother_gliding`) | 0.427 / 0.413 (`dsp_glide`) | 0.507 / 0.507 |

The rows do not all time the same work. Sapling's `osc_pm_pair`, `step_scale` and `smoother_gliding` scale a step by a ratio in `Double` every call, and the last two return its `Double` turns; the `dsp` and prototype parts convert a `Float` step or toggle between two prepared steps. The `dsp` step and glide parts keep their result by comparing steps (an integer test) where the prototype parts converted units to `Float`: `PhaseStep` exposes its quantized step only as `Double`, which would have timed a software conversion.

| Renderer, four voices struck every block, 256 frames | µs per block, SRAM / flash: mean, slowest | Slowest, share of the block |
|---|---:|---:|
| 48 kHz (`dsp_hit_voices=4 rate=48000`) | 2,236 / 2,216; 2,244 / 2,240 | 42.1 % / 42.0 % of 5,333 µs |
| 32 kHz (`dsp_hit_voices=4 rate=32000`) | 2,192 / 2,176; 2,196 / 2,180 | 27.4 % / 27.2 % of 8,000 µs |

Every `dsp_` part and renderer made 0 allocations.

## Board estimate

[`voice-m33-count.py`](voice-m33-count.py) now counts `HitVoice` from `dsp`'s parts and calibrates against the SRAM log above: 219.2 instructions per sample in the worst struck block, estimating 2.08–2.27 µs at the calibration parts' 1.43–1.55 cycles per instruction. The prototype at `f4379f99` counted 217.2; the prototype code the board ran on 2026-12-12 counted 225.5 and ran at 1.41. The board took 2.083 µs, 1.43 cycles per instruction, at the bottom of the estimate. The never-struck voice counts 135.3 instructions and took 1.407 µs, 1.56 cycles per instruction, just above the calibration range.

## wasm-gc

[`voice-render-gap.py`](voice-render-gap.py) times the voice compiled to wasm-gc under Node, six rounds in one process. Steady state (rounds 2–6), µs per 256-frame block, on the shared host, for the code of `cb304ed2`, whose strike configured each envelope once where `c79ef48c`'s configured it twice (per-sample work is the same):

| V8 | one voice: `render` / ticked in the caller | four, alternating tunings: `render` / caller | four, one tuning: `render` / caller |
|---|---:|---:|---:|
| default | 11.1–11.6 / 11.3–11.7 | 41.4–43.5 / 35.7–37.7 | 44.5–46.4 / 40.7–42.1 |
| `--no-wasm-inlining` | 16.5–17.4 / 16.7–17.0 | 65.0–67.5 / 65.9–68.4 | 62.4–64.0 / 64.3–65.9 |
| `--wasm-inlining-min-budget=2000` | 5.4–5.6 / 5.6–5.8 | 22.6–23.6 / 21.1–22.0 | 21.1–21.8 / 20.6–21.2 |

Two runs on `c79ef48c` overlapped other load on the host (load average 1.6–2.3), so they are not tabled: in one, four voices through `render` with `--wasm-inlining-min-budget=2000` went from 28 to 87 µs within the run; in the other, with default flags, they took 55–77 µs in rounds 2–6. As with the prototype voice, the default figures depend on V8's inlining budget at the call site more than on the arithmetic ([prototype record](voice.md#wasm-gc-rendering-through-render-2026-12-12)); four voices took at most 1.3 % of a 5,333 µs block in every variant of the tabled run.

## Since the board run

#612 (2026-12-13) added `Adsr::gate_on_with`, which takes a strike's stage lengths and starts the attack from the present level in one call; `HitVoice` restrikes with it. The emulator counts 217.8 instructions per sample in the worst struck block, against 219.2 for the code the board ran, and 135.3 never struck, unchanged. The probe also restrikes its envelope now, and since #615 changes its settings one at a time, so it prints 22926.666. Not measured on the board.

## Not covered

- The ESP32-S3.
- Control, conversion and DMA underruns in a playing firmware: the 42 % is the voices' share only.
- The browser's own graph render path after tier-up, which ADR-0044 leaves open.
- A comparison of the voice's output with STRIKE's Double voice, and a listening comparison.

The gate's remaining 4–7 % belongs to #443's voice design (see the prototype record's [next experiments](voice.md#board-estimate)).

## Reproduction

```sh
NEW_MOON_MOD=0 moon test scripts/float_study/hit_voice
python3 scripts/check-native-render-allocations.py
python3 docs/performance/float-study/voice-codegen.py
uv run --with 'unicorn==2.1.4' --with 'pyelftools==0.33' docs/performance/float-study/voice-m33-count.py
python3 docs/performance/float-study/voice-render-gap.py
```

To repeat the board run in Sapling (`38ac873`, bench at `instruments/bench`, `third_party/moondsp` at `92fd331`):

1. Copy moondsp's `dsp/*.mbt`, `trig/*.mbt` and `pitch/midi_note.mbt`, without `*_test.mbt` and `*_wbtest.mbt`, into `instruments/voice_dsp/`, `instruments/voice_dsp/trig/` and `instruments/voice_dsp/pitch/`, with `trig`'s `moon.pkg`. Give `voice_dsp` a `moon.pkg` importing `dowdiness/sapling-instruments/voice_dsp/{pitch,trig}` and `moonbitlang/core/{bench,float,math}`, and `pitch` an empty one.
2. Copy [`scripts/float_study/hit_voice/hit_voice.mbt`](../../../scripts/float_study/hit_voice/hit_voice.mbt) into `instruments/hit_voice/`, with a `moon.pkg` importing `dowdiness/sapling-instruments/voice_dsp` as `@dsp`.
3. Add `dowdiness/sapling-instruments/voice_dsp` as `@voice_dsp` and `dowdiness/sapling-instruments/hit_voice` to `instruments/bench/moon.pkg`.
4. Append [`scripts/float_study/sapling_parts/parts.mbt`](../../../scripts/float_study/sapling_parts/parts.mbt) to `instruments/bench/main.mbt` and wire it into `round()` as its header says. In `main_wbtest.mbt` the counts become 34 parts and 11 renderers.
5. Build with and without `-DSAPLING_COPY_TO_RAM=ON`.

At `c79ef48c` the tests, the allocation check, `voice-codegen.py` (16949.18) and the emulator count (219.2) reproduce exactly; later revisions differ as [Since the board run](#since-the-board-run) says. `voice-render-gap.py` depends on host load; its table is from `cb304ed2` ([wasm-gc](#wasm-gc)). The board figures need Sapling, a board and the voice and parts at `c79ef48c`; from a later revision, copy that revision's `dsp`, `trig` and `pitch` too, since the voice uses `Adsr::gate_on_with` from #612 on.
