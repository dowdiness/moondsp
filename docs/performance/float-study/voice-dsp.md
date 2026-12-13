# The voice hot path from `dsp`'s parts: generated code, emulator count and board times (2026-12-13)

Issue [#458](https://github.com/dowdiness/moondsp/issues/458), stage C4. Stages C1–C3 moved every candidate of the [prototype study](voice.md) into `dsp` ([ADR-0044](../../decisions/0044-voice-hot-path-numerics.md)). Stage C4 deleted the prototypes and pointed every measurement at `dsp`: a STRIKE-shaped voice built from `dsp`'s parts, [`scripts/float_study/hit_voice`](../../../scripts/float_study/hit_voice/hit_voice.mbt), stands where the prototype `HitVoice` stood.

**Result.** On the Pico 2 H a STRIKE-shaped voice from `dsp`'s parts takes **2.075 µs per voice-sample in its slowest block from SRAM and 2.150 µs from flash**, struck every block. That still **fails Sapling's 2.0 µs gate**, by 3.8 % and 7.5 %; the prototype voice took 2.118 µs and 2.236 µs. STRIKE's Double voice in the same firmware image takes 24.59 µs from SRAM (11.9 times slower) and 41.43 µs from flash. Four such voices struck every block take 2,241 µs per 256-frame block at 48 kHz from SRAM, 42 % of the block's 5,333 µs, which meets #327's 70 % for the voices alone; control and conversion are not in that figure. Every timed part allocates nothing and calls no software double routine.

## The voice

`HitVoice` keeps the prototype's per-sample work with `dsp`'s parts: six `Ramp`s (four unfolded steps in `Float` turns, the drive and the peak depth), three `Adsr`s that rise over the attack and decay to 0 with sustain 0 and no release, two `Oscillator` sines whose steps come from `PhaseStep::of_float_turns` every sample, and a `Float` drive curve. It strikes as STRIKE's voice does (Sapling `instruments/strike/voice`): from silence pitch and drive move at once and a pitch drop starts at its peak (an instant attack); otherwise they glide and the drop rises over the attack. Where the prototype's `OneShot` went idle after its decay, an `Adsr` rests in `Sustain` at 0; the voice then reads the carrier with an offset of 0, which plays the same samples. Its tests check that blocks of any sizes play what single ticks play, every sample finite and within ±1, and that a second strike before a tick sounds as that strike alone.

## Baselines and tools

| Item | Revision |
|---|---|
| moondsp | `dsp` at `f4379f99` (unchanged by stage C4), copied into Sapling as `instruments/voice_dsp`; the voice and parts of this commit |
| Sapling | `38ac873` (`perf/strike-dsp-bench`), whose own parts and Double STRIKE voice use moondsp `92fd331`, the revision of the [prototype run](voice.md#board-measurements) |
| Board | Pico 2 H, RP2350 at 150 MHz; Pico SDK 2.1.1, picotool 2.1.1, `-DPICO_BOARD=pico2 -DCMAKE_BUILD_TYPE=Release` |
| MoonBit | moon `0.1.20261126 (ccd306a)`, moonc `v1.0.0-rc1+3c0520448` |
| Arm GNU toolchain | `arm-none-eabi-gcc` 13.2.1 20231009 |

## Generated code and allocations

[`voice-codegen.py`](voice-codegen.py) follows calls from `dsp`'s roots (`Adsr`'s tick, gates and `configure`; `Oscillator`'s sine and waveform reads with and without an offset; `units_of_turns`; `BandLimitedOscillator`'s reads; `StepSmoother::tick`; `Ramp::tick` and `set_target`) and from `HitVoice::tick`, `render` and `strike`. On Cortex-M33 no reached function uses a double-precision instruction or calls a software double routine; on wasm-gc none has an `f64` operation, conversion or allocation; on JS no reached function has an allocation pattern. Since stage C4 the wasm-gc and JS probe drives `dsp`'s parts too, so every root is checked on all three; native, wasm-gc and JS print the same sum (16949.18). `HitVoice::tick` is 79 Cortex-M33 instructions without inlining and calls `Ramp::tick` ×6, `Adsr::tick` ×3, `PhaseStep::of_float_turns` ×2, `Oscillator::tick_sine` ×2 and `tick_sine_offset` ×1 (both sine reads appear because the voice takes one or the other). [`check-native-render-allocations.py`](../../../scripts/check-native-render-allocations.py) audits `HitVoice` beside `dsp`'s parts: no reached call allocates.

In the firmware, the timed `dsp_` closures and everything they reach call neither `__aeabi_d*` nor the counted allocator, in both ELFs (`arm-none-eabi-objdump -d`); Double and allocation remain only in setup (tunings, voice and renderer construction).

## Board measurements

Measured 2026-12-13, three full rounds from SRAM and three from flash, in one firmware image each. Each `dsp_` part's `us_per_call` agrees across rounds within 0.0005 µs from SRAM and 0.0002 µs from flash; its slowest block within 1 µs and 5 µs. Logs, saved by the owner from the terminal: [SRAM](board/2026-12-13-voice-dsp-sram-7042a8a6.txt), [flash](board/2026-12-13-voice-dsp-flash-d4cbe02b.txt). Figures below are the largest of the three rounds.

| UF2 | Code | text | SHA-256 |
|---|---|---:|---|
| `bench-c4-sram.uf2` | SRAM (`-DSAPLING_COPY_TO_RAM=ON`) | 164,508 B | `7042a8a67f9ff78530cf984c439cb97e5b28c7645d30eaa039d30a411e6b92f4` |
| `bench-c4-flash.uf2` | flash, XIP | 164,644 B | `d4cbe02b730ddca534934c6e3524c25690415c64b267f8668d8bbeed72db0d0c` |

| Voice at 32 kHz, µs per sample: mean / slowest block ÷ 256 | STRIKE's Double voice, SRAM | `dsp` voice, SRAM | Prototype, SRAM (2026-12-12) | STRIKE's Double voice, flash | `dsp` voice, flash | Prototype, flash (2026-12-12) |
|---|---:|---:|---:|---:|---:|---:|
| **Struck every block, alternating Kick and Snare (gate)** | 24.44 / 24.59 | 2.066 / **2.075** | 2.083 / 2.118 | 40.68 / 41.43 | 2.054 / **2.150** | 2.069 / 2.236 |
| Restruck with one tuning | 20.98 / 21.04 | 1.966 / 1.974 | 1.957 / 1.966 | 36.48 / 39.22 | 1.953 / 2.071 | 1.950 / 2.060 |
| Ringing (60 s, no drop) | 19.72 / 19.77 | 1.778 / 1.790 | 1.745 / 1.759 | 36.82 / 38.04 | 1.772 / 1.892 | 1.752 / 1.841 |
| Never struck | 17.07 / 17.07 | 1.410 / 1.423 | 1.538 / 1.548 | 25.80 / 26.49 | 1.401 / 1.552 | 1.546 / 1.700 |

The prototype columns come from another image ([2026-12-12](voice.md#board-measurements)), so the differences mix code and placement. STRIKE's Double voice ran from flash at 41.43 µs here against 24.93 µs in that image, with unchanged code: placement alone moves flash figures this much ([Sapling's report](https://github.com/dowdiness/sapling/blob/38ac873b64dd84a333ef768b50a6c5a1b9f93fc4/instruments/README.md#dsp-benchmark) saw 8–42 %), so the SRAM column is the comparison.

| Part, µs per call (SRAM / flash) | Sapling's part on `92fd331` | `dsp` part | Prototype part (2026-12-12) |
|---|---:|---:|---:|
| Sine, 48 kHz | 2.386 / 2.413 (`osc_sine`) | 0.273 / 0.267 (`dsp_osc_sine`) | 0.273 / 0.274 |
| PM pair, modulator step converted every sample | 6.044 / 6.100 (`osc_pm_pair`) | 0.756 / 0.763 (`dsp_pm_pair`) | 0.905 / 0.898 |
| Step on the audio path | 0.587 / 0.581 (`step_scale`) | 0.233 / 0.220 (`dsp_step_from_float`) | 0.167 / 0.160 |
| Moving ramp | none | 0.189 / 0.189 (`dsp_ramp_moving`) | 0.181 / 0.175 |
| Decaying envelope, 32 kHz | 1.374 / 1.395 (`adsr_decaying`) | 0.244 / 0.231 (`dsp_adsr_decaying`) | 0.256 / 0.237 |
| Sustaining envelope | 0.393 / 0.420 (`adsr_sustain`) | 0.100 / 0.100 (`dsp_adsr_sustain`) | 0.133 / 0.127 |
| Glide | 3.623 / 3.618 (`smoother_gliding`) | 0.427 / 0.420 (`dsp_glide`) | 0.507 / 0.507 |

The step and glide parts keep their result by comparing steps (an integer test) where the prototype parts converted units to `Float`; `PhaseStep` exposes its quantized step only as `Double`, which would have timed a software conversion. They are not the same measurement as the prototype rows.

| Renderer, four voices struck every block, 256 frames | µs per block, SRAM / flash: mean, slowest | Share of the block |
|---|---:|---:|
| 48 kHz (`dsp_hit_voices=4 rate=48000`) | 2,233 / 2,214; 2,241 / 2,265 | 42.0 % / 42.5 % of 5,333 µs |
| 32 kHz (`dsp_hit_voices=4 rate=32000`) | 2,190 / 2,174; 2,193 / 2,177 | 27.4 % / 27.2 % of 8,000 µs |

Every `dsp_` part and renderer made 0 allocations.

## Board estimate

[`voice-m33-count.py`](voice-m33-count.py) now counts `HitVoice` from `dsp`'s parts and calibrates against the SRAM log above: 218.6 instructions per sample in the worst struck block (the prototype voice: 217.2), estimating 2.08–2.26 µs at the calibration parts' 1.43–1.55 cycles per instruction. The board took 2.075 µs, 1.42 cycles per instruction, at the bottom of the estimate, as the prototype voice ran at 1.41. The never-struck voice counts 135.3 instructions and took 1.423 µs, 1.58 cycles per instruction, above the calibration range.

## wasm-gc

[`voice-render-gap.py`](voice-render-gap.py) times the voice compiled to wasm-gc under Node, six rounds in one process; steady state (rounds 2–6), µs per 256-frame block, on the shared host:

| V8 | one voice: `render` / ticked in the caller | four, alternating tunings: `render` / caller | four, one tuning: `render` / caller |
|---|---:|---:|---:|
| default | 11.1–11.6 / 11.3–11.7 | 41.4–43.5 / 35.7–37.7 | 44.5–46.4 / 40.7–42.1 |
| `--no-wasm-inlining` | 16.5–17.4 / 16.7–17.0 | 65.0–67.5 / 65.9–68.4 | 62.4–64.0 / 64.3–65.9 |
| `--wasm-inlining-min-budget=2000` | 5.4–5.6 / 5.6–5.8 | 22.6–23.6 / 21.1–22.0 | 21.1–21.8 / 20.6–21.2 |

As with the prototype voice, the default figures depend on V8's inlining budget at the call site more than on the arithmetic ([prototype record](voice.md#wasm-gc-rendering-through-render-2026-12-12)); four voices take at most 1.3 % of a 5,333 µs block in every variant.

## Not covered

The ESP32-S3; control, conversion and DMA underruns in a playing firmware, so the 42 % is the voices' share only; the browser's own graph render path after tier-up; a listening comparison. The gate's remaining 4–8 % belongs to #443's voice design (see the prototype record's [next experiments](voice.md#board-estimate)).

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

The tests, the allocation check, `voice-codegen.py` and the emulator count reproduce exactly on the code of this commit; `voice-render-gap.py` reproduces within host noise. The board figures need Sapling and a board.
