# A 1 kHz control stream at two audio rates

For [#395](https://github.com/dowdiness/moondsp/issues/395), direct calls
and `Chain(detector, smoother)` gave the same samples and similar host
times. Keep the integer clock local. Its remainder belongs to the detector
and survives both empty blocks and a change of block size.

## Which frame changes?

This [mono experiment](../../dsp/control_meter_test.mbt) uses the
[energy measurements from #670](https://github.com/dowdiness/moondsp/issues/670).
Accumulate power P and first-difference power D in Double every sample,
using `state += (input - state) / (0.008 * Fs)`. Start with zero power
and previous sample. After each frame add 1,000 to the integer remainder.
When it reaches Fs subtract Fs and compute

```text
b = Fs / π × asin(sqrt(clamp(D / (4P + 1e-18), 0, 1))) if P > 1e-12, else 0
target = Float(sqrt(P) × (1 + b / Fs))
```

The example combines RMS and brightness in one target. Write the target
to a four-Float ring (16 payload bytes) and select the just-written
value or a previous tick. Hold it from the **following** sample, feeding
an audio-rate Float pole with 4 ms time constant. Reset all state before
consuming the reset frame. The first eligible index after reset is
ceil((lag + 1) × Fs / 1000), relative to that frame. The detector and
smoother affect the size of the change.

| Rate | Gaps in one second | First eligible frame at lag 0 / 1 / 3 |
|---|---|---|
| 48 kHz | 1,000 × 48 | 48 / 96 / 192 |
| 44.1 kHz | 900 × 44 and 100 × 45 | 45 / 89 / 177 |

The [tests](../../dsp/control_meter_replay_test.mbt) compare every prefix
count to floor(N × 1000 / Fs) and all output bits to an indexed history.
They include reset at 317, more than a second of continuation, silence,
equal-power DC and alternating inputs, and near-silence. Dropping the
fraction failed at frame 44 (expected remainder 900, got 0). Using
the new target immediately failed at frame 47 at 48 kHz. Reading the
wrong tap, retaining the ring on reset and omitting the floor also failed.

## Host measurement

Run `NEW_MOON_MOD=0 moon test dsp/control_meter_replay_test.mbt --target native --release`
and repeat with JS and Wasm-GC. Run `bash scripts/bench-composition/run.sh meters`
for the [same release builds and counting method](2026-12-19-dsp-composition.md),
using lag three. Four VM batches, two orders and five measured sweeps
after five warmups give 40 sweep means per cell. Each sweep covers
262,144 deterministic inputs. The two paths use the same detector
and pole, so this comparison isolates wiring.

Times in µs per 128-frame block. D is direct and G is generic. Maxima
come from separate individual calls. The last two columns give medians
for one-frame calls in ordinary and readout frames respectively.

| Host | kHz | D mean ± SD | G mean ± SD | G/D | Max D / G | Ordinary D / G | Readout D / G |
|---|---:|---:|---:|---:|---:|---:|---:|
| Native | 48 | 0.924 ± 0.008 | 0.923 ± 0.011 | 0.999 | 27.59 / 20.61 | 0.029 / 0.029 | 0.058 / 0.049 |
| Native | 44.1 | 0.926 ± 0.015 | 0.924 ± 0.009 | 0.997 | 39.03 / 36.45 | 0.029 / 0.029 | 0.058 / 0.049 |
| Wasm-GC | 48 | 0.938 ± 0.010 | 0.940 ± 0.009 | 1.002 | 91.63 / 42.69 | 0.069 / 0.059 | 0.098 / 0.088 |
| Wasm-GC | 44.1 | 0.940 ± 0.012 | 0.944 ± 0.014 | 1.005 | 56.86 / 43.33 | 0.059 / 0.059 | 0.088 / 0.088 |

The one-frame scan groups the first 16,384 calls of each replay by
absolute frame, including timer and call overhead. Small differences
approach timer resolution. Retain `ticks.csv`, `raw.jsonl` and
`summary.csv` for the full results including 64 and 256. Both paths
used four setup allocations (160 live usable bytes) on Native and
four setup constructors on Wasm-GC (bytes unmeasured). Cold render,
reset and repeated render counted zero in all 32 cells. The generated
object text was 3,186 / 3,218 bytes and Wasm modules 3,574 / 3,595.
Device timing remains open. The stereo calibration and the 2026-12-22 ramp comparison are recorded separately.

## Linear ramp comparison (2026-12-22)

The [causal ramp follow-up](../development/2026-12-22-dsp-mixed-rate-ramp.md)
keeps the same integer clock, four-slot history and 4 ms pole, but linearly
moves from the previous target to the new one over the next tick interval
(44/45 frames at 44.1 kHz, 48 at 48 kHz). Direct and `Chain(RampMeter, Pole)`
replays matched the indexed reference bit-for-bit across both rates, lags
0/1/3, reset and uneven blocks, with every tick count/remainder matched.

Re-running `bash scripts/bench-composition/run.sh meters` on the host above
adds the ramp paths (128-frame mean µs, direct / generic):

| Target | Rate | Hold | Ramp | Ramp setup / live bytes | Ramp code B |
|---|---:|---:|---:|---:|---:|
| Native | 48 kHz | 0.979 / 0.970 | 1.018 / 1.028 | 5 / 200 | 3,394 / 3,410 |
| Native | 44.1 kHz | 0.977 / 0.997 | 1.022 / 1.032 | 5 / 200 | 3,394 / 3,410 |
| Wasm-GC | 48 kHz | 1.192 / 1.178 | 1.105 / 1.091 | 5 / unmeasured | 3,981 / 4,002 |
| Wasm-GC | 44.1 kHz | 1.028 / 1.028 | 1.119 / 1.118 | 5 / unmeasured | 3,981 / 4,002 |

Cold render, reset and replay counted zero allocations in every ramp cell;
all fingerprints matched across targets and schedules. One-frame medians
(µs, ordinary / tick) and maximum 128-frame blocks (direct / generic) from
the same run:

| Target | Rate | Ordinary | Tick | Max 128-frame block |
|---|---:|---:|---:|---:|
| Native | 48 kHz | 0.029 / 0.029 | 0.059 / 0.059 | 28.169 / 50.082 |
| Native | 44.1 kHz | 0.029 / 0.029 | 0.059 / 0.059 | 29.740 / 20.100 |
| Wasm-GC | 48 kHz | 0.068 / 0.068 | 0.098 / 0.098 | 33.905 / 110.584 |
| Wasm-GC | 44.1 kHz | 0.068 / 0.068 | 0.098 / 0.098 | 47.788 / 42.219 |

The benchmark parses the numeric sample rate independently of the workload
suffix and verifies that ordinary and tick groups are populated with the
expected tick count (2,728 at 48 kHz and 2,968 at 44.1 kHz across the eight
one-frame replays). The ramp reduces the control step before the pole by
about 48× at 48 kHz and 44× at 44.1 kHz and differs from hold after the pole
by about 0.013 peak on the gated-tone fixture. It is a sound-choice
alternative, not a measured speed improvement; hold remains the default.
Device timing remains open.
