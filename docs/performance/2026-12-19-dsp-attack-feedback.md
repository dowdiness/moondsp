# Dry attack feedback on the host

The [listening study](../development/2026-12-19-dsp-attack-feedback.md)
uses two meters, two attack histories and two running clocks. All routes,
even Off, run both synths and both detectors. These measurements include
the performance through the mono monitor, before the offline room and
file encoding.

## Reproduce

From the repository root on Linux with glibc, the MoonBit toolchain, a
C compiler, Python 3 and Node 24, run the [host harness](../../scripts/bench-composition/run.sh).

```sh
for mode in detectors attack music; do
  bash scripts/bench-composition/run.sh "$mode" || exit 1
done
```

Each run prints the directory containing `environment.txt`, the release
artifacts, raw times in `raw.jsonl`, `summary.csv` and `ticks.csv`.
`frames` in the summary is the block length. `code_B` uses the Native
object text column or the length of the Wasm or JS module, so compare
only within one target. JS heap counters and non-Native live bytes are
empty. A JS run has a separate heap diagnostic below.

* **detectors** uses 262144 frames with a unit impulse every 12000.
  Compare relative rise (`direct`) and the issue's hysteresis (`level`).
  Verify all 22 reads against integer control times from absolute frame
  numbers. The first pulse encodes 1, later pulses 1 + interval in ms.
* **attack** runs the seven edited study takes, 576000 frames each.
  **music** runs the three edited songs, 768000 frames each. Compare
  `direct` with an optional preallocated recorder (`record`). Compare
  all Float bits against the 128-frame direct run on the same target.
  For an independent cross-check compare `pulse-native.bin` with the
  `pulse-edit-mix.f32le` from `reply.py` and similarly for each route.
  These files contain the dry mono mix. The WAVs for the songs also
  include the stereo room.

This run used base `3f3382fc` plus the study, Ryzen 7 6800H on WSL2,
MoonBit `v1.0.0-rc2+ca74ebe6d`, GCC 13.3 (`-O3 -ffp-contract=off`),
Binaryen 125 and Node 24.14.1. CPU scheduling was shared. Each mode
uses four complete batches in fresh Node processes with fixed release
artifacts. The host interrupted the second study batch and the fourth
music batch. Both partial batches were discarded and rerun in full with
the same binaries.

## Processing time

Values are **mean / p99 / worst observed block** in µs for 128 frames.
Means use 40 full sweeps per condition (four batches, both orders,
five measured sweeps after five warmups). Percentiles and maxima come
from eight additional passes, timing one call at a time after two
call-by-call warmups. The calls include host overhead. The 1-frame
diagnostic times only the first 16384 blocks per pass and verifies
the rest of the output. Sweeps always cover the complete take.

| 128 frames | Native | Wasm-GC | JS |
|---|---:|---:|---:|
| 48 kHz relative | 0.96 / 1.88 / 23.52 | 0.91 / 2.87 / 34.20 | 0.98 / 2.91 / 166.92 |
| 48 kHz issue | 0.96 / 0.99 / 37.75 | 0.92 / 1.09 / 44.49 | 0.98 / 1.27 / 37.95 |
| 44.1 kHz relative | 0.95 / 0.99 / 20.20 | 0.92 / 1.25 / 47.01 | 0.98 / 1.87 / 78.21 |
| 44.1 kHz issue | 0.96 / 1.00 / 24.85 | 0.92 / 1.11 / 29.98 | 0.99 / 1.44 / 28.75 |
| Off | 7.21 / 12.23 / 44.96 | 14.97 / 27.73 / 198.80 | 36.61 / 63.86 / 527.22 |
| Off + trace | 8.55 / 14.26 / 715.56 | 15.68 / 26.81 / 306.07 | 37.31 / 71.83 / 452.32 |
| RMS | 7.31 / 12.07 / 55.67 | 15.76 / 29.38 / 82.58 | 34.42 / 62.35 / 909.35 |
| RMS + trace | 8.75 / 14.73 / 83.53 | 15.35 / 26.84 / 2677.43 | 37.91 / 65.39 / 2329.67 |
| Pulse | 7.34 / 13.10 / 82.01 | 14.87 / 26.36 / 1888.40 | 37.43 / 65.51 / 389.97 |
| Pulse + trace | 8.61 / 13.71 / 63.59 | 15.53 / 31.57 / 91.36 | 38.49 / 67.31 / 1017.82 |
| Interval | 7.32 / 12.33 / 76.02 | 14.96 / 26.68 / 85.09 | 35.75 / 64.31 / 2366.17 |
| Interval + trace | 8.65 / 15.23 / 91.82 | 15.42 / 26.59 / 1009.65 | 38.80 / 68.89 / 400.89 |
| Hybrid | 7.41 / 12.40 / 48.83 | 15.08 / 27.32 / 6073.28 | 33.93 / 62.35 / 972.13 |
| Hybrid + trace | 8.67 / 14.10 / 180.05 | 15.70 / 26.24 / 1028.64 | 38.97 / 67.34 / 2970.67 |
| Colour | 7.45 / 13.07 / 148.12 | 15.01 / 26.67 / 88.18 | 36.25 / 70.55 / 635.19 |
| Colour + trace | 8.83 / 14.28 / 4033.66 | 15.59 / 25.79 / 91.12 | 38.53 / 68.31 / 350.38 |
| One-way | 7.29 / 12.06 / 137.76 | 15.09 / 26.80 / 693.89 | 34.68 / 64.53 / 506.57 |
| One-way + trace | 8.68 / 14.92 / 71.79 | 15.59 / 26.33 / 76.28 | 40.40 / 68.03 / 2406.86 |
| Lanterns | 8.47 / 15.53 / 1034.97 | 16.26 / 32.63 / 1643.58 | 40.49 / 74.28 / 474.06 |
| Lanterns + trace | 9.71 / 17.70 / 104.51 | 17.51 / 41.44 / 2019.01 | 45.15 / 80.18 / 2135.08 |
| Stones | 6.25 / 12.14 / 71.64 | 12.18 / 30.18 / 123.37 | 29.07 / 65.43 / 877.57 |
| Stones + trace | 7.73 / 15.31 / 116.30 | 13.51 / 29.73 / 118.02 | 33.07 / 70.98 / 408.42 |
| Signals | 8.44 / 16.55 / 1914.07 | 16.54 / 27.80 / 356.61 | 43.12 / 94.25 / 603.86 |
| Signals + trace | 9.85 / 17.66 / 122.18 | 17.91 / 31.61 / 133.27 | 48.87 / 95.68 / 548.43 |

At 48 kHz, 128 frames span 2666.67 µs. Pooling all instrument routes,
with and without recording, gives these outliers. For each target take
the slowest block and look up the largest of the other seven times at
the same offset in the same build.

| Target | Over 2666.67 µs / observed | Slowest route and first frame | Max µs | Max on repeat µs |
|---|---:|---|---:|---:|
| Native | 1 / 792000 | Colour + trace at 56320 | 4033.66 | 10.78 |
| Wasm-GC | 2 / 792000 | Hybrid at 28288 | 6073.28 | 13.47 |
| JS | 1 / 792000 | Hybrid + trace at 245248 | 2970.67 | 27.61 |

The large excursions did not recur at those frames. The timing data do
not identify their cause. Average cost gives little reason to choose a
mapping on speed here. The replay log is useful for checks but expensive
in memory.

The one-frame medians below separate the regular power update from
the frames that also read RMS and decide on a pulse. The full instrument
also reads brightness and sets two rates. Times in µs include timer and
call costs. Differences near the timer resolution are inconclusive.

| Ordinary / readout at 48 kHz | Native | Wasm-GC | JS |
|---|---:|---:|---:|
| Relative detector | 0.030 / 0.030 | 0.080 / 0.090 | 0.060 / 0.070 |
| Pulse duet | 0.061 / 0.111 | 0.120 / 0.181 | 0.222 / 0.359 |

## Memory

Native counts references wrapped at link time to `malloc`, `calloc` and
`realloc`, using `free` to maintain live glibc usable sizes. The delta
across construction includes scores, voices and any trace. Input and
output arrays already allocated at module start, the stack and process
overhead are excluded. Wasm-GC counts executed `struct.new*` and
`array.new*` instructions in a separately instrumented module. Both
measurements are separate from timing.

| Instrument | Native live B | Native calls | Wasm-GC constructions |
|---|---:|---:|---:|
| Mono meter and detector | 272 | 6 | 6 |
| Study | 4,384 | 129 | 129 |
| Study + trace | 32,889,288 | 154 | 154 |
| Lanterns | 8,392 | 203 | 208 |
| Lanterns + trace | 43,857,584 | 228 | 233 |
| Stones | 8,392 | 203 | 208 |
| Stones + trace | 43,857,584 | 228 | 233 |
| Signals | 8,392 | 203 | 208 |
| Signals + trace | 43,857,584 | 228 | 233 |

The five RMS readings cost 40 payload bytes per detector. A trace adds
two sets of 28 bytes per frame (phase, rate, cell index, velocity, dry)
plus 24 bytes and one pulse flag per voice per ms. For 12 s that is
32,832,000 numeric bytes plus 24,000 flags, before headers or padding.
The module output alone is four bytes per frame. Wasm-GC object sizes
and JS retained heap sizes were not measured.

The first full render, reset and second render each measured zero
allocations in all 192 instrumented conditions. Reset clears the output
and rewinds the recorder. In a disposable build, retaining one new
two-element array per 128-frame block produced exactly 4500 allocations
on each render in Native and Wasm-GC for Pulse, both with and without
recording. The audio hash was unchanged. This checks that both counters
notice a real allocation on this path.

### JavaScript runtime

Use the attack results directory as `dir`. The [probe](../../scripts/bench-composition/profile-js.mjs)
checks the first and final outputs against the same reference bits.

```sh
tool=scripts/bench-composition/profile-js.mjs
node --trace-gc "$tool" "$dir/pulse-direct/probe.mjs" "$dir/pulse-native.bin"
node "$tool" "$dir/pulse-direct/probe.mjs" "$dir/pulse-native.bin" --sample
node --experimental-wasm-custom-descriptors --trace-gc "$tool" "$dir/pulse-direct/probe.wasm" "$dir/pulse-native.bin"
```

Observe the first render separately from four reset/replay cycles after
12 warmups. For the JS module the second command uses the
[Node inspector](https://nodejs.org/docs/latest-v24.x/api/inspector.html)
with [V8 heap sampling](https://chromedevtools.github.io/devtools-protocol/v8/HeapProfiler/#method-startSampling)
at an 8192-byte interval, including collected objects. Sum the sampled
sizes under the generated module's call sites. These are statistical
estimates. Profiling can change JIT behavior. GC lines count collections
in the marked region of a separate process.

Across three processes per case, the default JS Pulse run showed
26–27 GC lines during the first render and 87 during the four warm
replays. Sampled estimates for the latter spanned 370–472 MB in total.
The largest site varied between the sine, mode and bar routines.
The isolated 48 kHz detector had zero GC lines in both regions and
0–19 heap samples in the warm region. The Wasm-GC Pulse runs had
zero GC lines. The generated JS has no explicit allocation on the
ordinary signal path that explains the observed volume.

Raising three V8 inlining limits on the same JS artifact reduced the
four-replay count to zero collections but still yielded 3–10 heap
samples, with nine collections during first use. All outputs matched.
This diagnostic is specific to this engine. The harness keeps Node's
defaults for timing.

```sh
node --max-inlined-bytecode-size=2000 --max-inlined-bytecode-size-cumulative=12000 \
  --max-inlined-bytecode-size-absolute=24000 "$tool" \
  "$dir/pulse-direct/probe.mjs" "$dir/pulse-native.bin" --sample
```

Treat JS as a replay and offline export target here. For a JS host use
the Wasm-GC module when testing the fixed-storage processing path.
Neither the counters nor the block timings establish a real-time
guarantee. No board, browser audio thread or external sync was measured.
