# Layers in one performance

`moondsp render --layers` measures every layer while the score plays once
(#740), instead of playing it again for each layer and each part. A
three-minute song with seven layers takes a third of the time, and a score
with 56 layers a tenth. Rendering without `--layers` costs the same as before.

Before is `8ee47580`; after includes the removal of solo playback. Release
builds, 48 kHz, 128-frame blocks, on a shared 8-core WSL2 machine, old and new
alternating. Compare within a row only.

| Native render, user time | Before, `--layers` | After, `--layers` | After, without |
|---|---:|---:|---:|
| Three-minute song from #740, 7 layers | 22.52 s | 7.15 s | 5.40 s |
| 48 s of a generated score, 56 layers | 31.29 s | 2.74 s | 1.80 s |
| `light-orbit.mini`, 32 cycles | 9.67 s | 2.11 s | not measured |

Each is the minimum of two runs.

## Nobody observing

| Workload | Before | After |
|---|---:|---:|
| Native, 16 cycles of the three-minute song, minimum | 0.943 s, 0.933 s | 0.945 s |
| The same, median | 0.961 s, 0.971 s | 0.971 s |
| Wasm-GC in Node, pattern with drums, pluck and pad, per block | 93.6 µs | 94.3 µs |
| Wasm-GC in Node, one drum, per block | 33.4 µs | 32.6 µs |

Native rows are 12 runs, with the old build entered twice to show how far one
build differs from itself. Earlier runs, while other builds used the machine,
read 1–15% slower for the new build. That disappeared once the machine was
quiet.

With an observer that reads one sample, the Wasm-GC blocks took 105.1 µs and
33.5 µs.

## The output did not change

WAV files matched byte for byte between the old build, the new build, and the
new build with `--layers --events`, for the 15 scores in `examples/` and 12
written to stress stealing, ducking, overlapping parts and sends.

## Allocations

`scripts/check-render-allocations.sh` counts the same Wasm-GC constructions with
and without a voice observer: 59,038, 51,441 and 52,796 per 1,000 blocks for its
three active scores. The check fails if no voice is reported.

## Rejected

- Passing each report as a value type: seven Wasm-GC constructions a report.
- Transforming two layers at once for their brightness: 6–11% faster with
  `--layers`, for about 20 more lines.
