# Project samples: playback comparison, 2026-12-12

On a Linux x64 orb, compare release browser Wasm at `2e90d6c0` with the
project catalog. Use [Glass Lung's generated FLAC](../../examples/local-samples/README.md)
in the old `upright_a4` slot and the new `breath` slot, respectively, plus
the same factory `piano_c4`. Play `note("A4 A5").s("breath") + s("piano_c4")`
at 48 kHz, 128 frames per callback. After 750 blocks, time five consecutive
runs of 3,000 blocks under Node. Separately instrument release Wasm with
`scripts/instrument-wasm-allocations.py` and reset counters after warmup.

| Measurement | Factory slot | Local slot |
|---|---:|---:|
| Median elapsed per 3,000 blocks, first run | 202.53 ms | 224.34 ms |
| Median elapsed per 3,000 blocks, repeat | 214.87 ms | 201.47 ms |
| Wasm GC constructions in 15,000 blocks | 2,625,827 | 2,625,827 |

The counts include existing player and pattern work. They exclude declaration,
score admission, transfer and JS. The first run overlapped native tests;
the timing difference reversed in the repeat. These runs establish neither a speedup nor
zero allocations across the player. No device deadline or browser GC pause
was measured. With the same generated audio, native and browser Wasm left
channels over 96,000 frames correlated above 0.999999 at zero lag; before
Live's gain adjustment the Wasm amplitude was 1.66667 times native.

One native `render --cycles 1 --events … --out …` of the factory-only phrase
with the original upright recording used 54,644 KiB peak RSS before and
57,416 KiB after (`/usr/bin/time -f %M`). WAV and all six JSONL onsets matched
byte for byte, including the default tail window. The new CLI with `breath`
and piano, WAV only, peaked at 57,596 KiB. These are individual process peaks,
not per-recording costs. A 96,000-frame store test exercises capacity refusal
during release and ten subsequent reloads. It does not measure browser heap growth.
