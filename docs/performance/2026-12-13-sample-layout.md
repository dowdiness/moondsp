# Worklet sample registration and exchange

2026-12-13 · [ADR-0045](../decisions/0045-project-samples.md)

On Linux x64 with Node 26, compare `6c9e5301` and the store-owned layout
using the release browser wasm-gc module. Start `s("bd")` at 48 kHz with
128-frame blocks. Reset `scripts/instrument-wasm-allocations.py` counters
around each operation. Medians across nine fresh instances:

| Operation | Previous Wasm GC constructions | Store-owned layout |
|---|---:|---:|
| Register `breath0`, MIDI 69 | 44 | 0 |
| Register `breath0` through `breath52` together | 2,280 | 0 |
| Load 16,384 mono frames | 1 | 0 |
| Replace that waveform during playback | 1 | 0 |
| Refuse 1,440,001 frames | 1 | 0 |
| Render 100 blocks of `s("bd")` | 12,300 | 12,300 |

Without instrumentation, median time including name writes and publication
was 0.0244 → 0.0219 ms for one name and 0.474 → 0.131 ms for 53. These are
short Node measurements, not browser deadlines. The buffer reserves 53 name
arrays of 64 Int32 units, 54 prefix views and 53 staging states at setup.
Player retains one
voice-marking closure instead of constructing one per transfer.

Run `scripts/check-render-allocations.sh` to guard the single, extended and
replayed layouts and transfer path. The counters exclude JS, message cloning,
startup and worker decoding. The result does not imply allocation-free score
compilation or rendering. [#570](https://github.com/dowdiness/moondsp/issues/570)
tracks worklet score admission separately.
