# First stereo block from a new score

On 2026-12-17, I compared two versions of the new `render` API in the
working tree based on `9c4b16ab`. The first version decoded and installed
every bundled recording for each call. The second version loads the
recordings the music uses. The comparison covers two implementations
within this change. The base revision had no equivalent API.

## Method

```sh
NEW_MOON_MOD=0 moon bench render/music_benchmark_test.mbt --target wasm-gc --release
```

AMD Ryzen 7 6800H, Linux, `moon 0.1.20261207`, MoonBit
`1.0.0-rc2+ca74ebe6d`. Each iteration renders 128 stereo frames at
48 kHz on a fresh context with the standard voices and effects. It reads
one sample to retain the output. The MoonBit pattern is built before the
loop. Each Mini iteration also compiles the source. The first two cases
play middle C and a kick. The third plays the recorded piano sample.

| Music | Decode every recording, ms | Load as needed, ms | Iterations per group, before and after |
|---|---:|---:|---:|
| MoonBit | 259.72 ± 6.00 | 7.11 ± 0.09 | 1 and 15 |
| Mini | 257.21 ± 4.18 | 7.37 ± 0.11 | 1 and 14 |
| Mini piano | 256.06 ± 3.40 | 65.37 ± 7.67 | 1 and 1 |

I repeated the benchmark with the final length API and sample selection
restricted to reachable expressions. MoonBit measured 8.22 ± 0.10 ms,
Mini 8.50 ± 0.10 ms and Mini piano 78.76 ± 10.81 ms, respectively
12, 12 and 1 iterations per group. All three remained well below the
cost of decoding every waveform.

The values are mean ± standard deviation across ten groups. The runner
chose the iteration counts. Runs on a shared machine include variation
from GC and scheduling. They measure a fresh render in a warm process.
They exclude process startup, WAV encoding, disk I/O and audio device
latency. They give no deadline guarantee for a realtime callback.

## Decision

Keep FLAC decoding out of synthesis-only requests. Mini can list the
samples referenced by reachable expressions before playback. Arbitrary
MoonBit queries can select a sample during playback, so only the offline
renderer loads it on first use. Both paths reserve space for the standard
bank at the requested rate and reuse the installed waveform within one
request. The benchmark covers elapsed time. Peak memory remains unmeasured.
