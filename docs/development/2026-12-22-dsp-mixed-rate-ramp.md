# Hold or ramp a 1 kHz control target?

This [#395](https://github.com/dowdiness/moondsp/issues/395) follow-up to the
[1 kHz control stream](../performance/2026-12-19-dsp-control-meter.md) compares the existing
zero-order hold with a causal linear ramp between consecutive targets. The
integer remainder clock, four-slot history and 4 ms audio-rate pole stay
unchanged. Both forms are test-local; no public API changes.

## Causal ramp

`ControlMeter` computes a target only when the integer remainder reaches
`Fs`. At tick `k` its old target still feeds the tick frame; the new target
starts on the following frame. A hold keeps that new target until the next
tick. The ramp instead walks from the old target to the new target over the
next tick interval:

```text
L = ceil((Fs - remainder) / 1000)
for j = 1..L: value = from + (to - from) × Float(j / L)
value(L) = to
```

At 48 kHz `L = 48`. At 44.1 kHz `L` alternates between 44 and 45 exactly as
the integer clock does. The ramp uses only the current and previous target
and the known remainder, so it needs no lookahead. It reaches the new target
at the same tick-frame endpoint as the hold; the difference is how quickly
the interval moves there. On the tick frame both forms still return the old
target. Reset clears the ramp together with the meter and pole.

## Reference and replay checks

The [model](../../dsp/control_ramp_test.mbt) wraps the existing `ControlMeter`
and adds `current`, `from`, `to`, `step` and `length`. The
[replay tests](../../dsp/control_ramp_replay_test.mbt) compute tick targets
from indexed input and independently reconstruct the ramp and pole. They
cover:

- 44.1 and 48 kHz, lag 0/1/3, reset at frame 317, and uneven schedules
  including empty, single-frame and partial final blocks;
- `DirectRampMeter` and `Chain(RampMeter, Pole)` agreeing bit-for-bit with
  the indexed reference on every sample;
- every tick count and remainder matching `floor(frames × 1000 / Fs)`:
  1,000 × 48-frame gaps at 48 kHz and 900 × 44 + 100 × 45 at 44.1 kHz;
- the first eligible frame after reset
  `ceil((lag + 1) × Fs / 1000)`: 48 / 96 / 192 at 48 kHz and
  45 / 89 / 177 at 44.1 kHz, with zero before it;
- on every tick frame the ramp and hold returning the same delayed target;
  both first become nonzero on the same following frame, while the ramp's
  first value is smaller.

Detector response, control lag and pole smoothing stay separate: the target
changes only at the integer tick, lag shifts whole tick slots, and the 4 ms
pole receives the held or ramped target after that.

## Hold versus ramp on a gated tone

A 440 Hz, amplitude 0.4 tone is gated on for a quarter second, off for a
quarter, on for a quarter, then silent for a quarter, at both sample rates.
The ramp reduces the target step while the 4 ms pole partly smooths both.
Values are measured from the test fixture before any listening judgement.

| Rate | First pole output hold / ramp | Max target step hold / ramp | Max pole difference | RMS difference |
|---:|---:|---:|---:|---:|
| 48 kHz | 5.4009e−4 / 1.1252e−5 | 1.0397e−1 / 2.1660e−3 | 1.2778e−2 at frame 126 | 1.7806e−3 |
| 44.1 kHz | 5.8901e−4 / 1.3386e−5 | 1.0420e−1 / 2.3681e−3 | 1.2791e−2 at frame 151 | 1.7773e−3 |

The ramp makes the per-sample target jump about 48 times smaller at 48 kHz
and 44 times smaller at 44.1 kHz before the pole. After the shared pole the
peak difference is about 0.013 in target units and the final difference
after silence is below 2e−9. The pole masks
most of the step, but the ramp moves the control value gradually instead of
at a tick boundary. Choosing between them is a sound/timbre decision, not a
correctness requirement.

## Host cost

The existing [benchmark](../../scripts/bench-composition/run.sh) `meters`
mode now also links `DirectRampMeter` and `Chain(RampMeter, Pole)` at lag 3.
The run used the same host and release settings as
[the earlier meter report](../performance/2026-12-19-dsp-control-meter.md):
Ryzen 7 6800H, WSL2 x86-64, MoonBit 0.1.20261207 / moonc
1.0.0-rc2+ca74ebe6d, GCC 13.3 and Binaryen 125, with the tree based on
`54988f65`.

At 128 frames, mean ± SD in µs per block (direct / generic):

| Target | Rate | Hold | Ramp | Ramp code bytes |
|---|---:|---:|---:|---:|
| Native | 48 kHz | 0.979 ± 0.028 / 0.970 ± 0.014 | 1.018 ± 0.028 / 1.028 ± 0.012 | 3,394 / 3,410 |
| Native | 44.1 kHz | 0.977 ± 0.029 / 0.997 ± 0.032 | 1.022 ± 0.047 / 1.032 ± 0.031 | 3,394 / 3,410 |
| Wasm-GC | 48 kHz | 1.192 ± 0.460 / 1.178 ± 0.406 | 1.105 ± 0.025 / 1.091 ± 0.022 | 3,981 / 4,002 |
| Wasm-GC | 44.1 kHz | 1.028 ± 0.019 / 1.028 ± 0.016 | 1.119 ± 0.027 / 1.118 ± 0.021 | 3,981 / 4,002 |

Ramp generic/direct ratios stay between 0.987 and 1.010; hold
generic/direct ratios range from 0.988 to 1.021 in the same run.
On Native, ramp setup measured 5 allocations and 200 live bytes versus 4 and
160 for hold (+40 B live including the extra meter handle/header); Wasm-GC
measured 5 setup constructors versus 4, with bytes unmeasured. Native code
text increased by 272 bytes and Wasm module bytes by 389 bytes. Cold render,
reset and replay counted zero allocations in every ramp cell. Native and
Wasm-GC fingerprints matched across all schedules, rates and forms.

One-frame medians in µs (ordinary / tick) and the maximum observed
128-frame block (direct / generic) from the same run:

| Target | Rate | Ordinary | Tick | Max 128-frame block |
|---|---:|---:|---:|---:|
| Native | 48 kHz | 0.029 / 0.029 | 0.059 / 0.059 | 28.169 / 50.082 |
| Native | 44.1 kHz | 0.029 / 0.029 | 0.059 / 0.059 | 29.740 / 20.100 |
| Wasm-GC | 48 kHz | 0.068 / 0.068 | 0.098 / 0.098 | 33.905 / 110.584 |
| Wasm-GC | 44.1 kHz | 0.068 / 0.068 | 0.098 / 0.098 | 47.788 / 42.219 |

The benchmark parses the numeric sample rate from the workload prefix,
checks that both ordinary and tick measurement groups are populated, and
asserts the expected tick count (`floor(16384 × 1000 / Fs)` per call group:
2,728 at 48 kHz and 2,968 at 44.1 kHz across the eight replays).

These are host measurements, not a deadline guarantee. The ramp is not a
clear speed win; it is a small state and code increase for smoother control
steps. Keep the hold as the default until a musical or device need selects
the ramp. Stereo detection, interpolation calibration, actual listening and
device timing remain separate work.
