# Silent pools and zero-level sends

Skipping voice pools that cannot sound, and leaving a voice out of the buses
it sends nothing to (#739), renders a three-minute song in 14% less CPU time
natively and shortens browser audio callbacks by about a quarter. The audio is
unchanged.

Before is `fa091b44`; after is `b9450661`. Release builds, `moon` 0.1.20261207
(454d7df), 48 kHz, 128-frame blocks, on a shared 8-core WSL2 machine. Old and
new builds alternated. Compare within a row only: the same build varied by up
to 20% between sessions.

| Workload | Before | After |
|---|---:|---:|
| Native render, three-minute song from #740, user time | 5.96 s | 5.12 s |
| Native render, `voice-leading-ab.mini`, user time | 3.60 s | 2.61 s |
| Wasm-GC in Node, three-minute song, per block | 95.3 µs | 71.3 µs |
| Wasm-GC in Node, `sidechain-pulse.mini`, per block | 97.5 µs | 71.9 µs |
| Chromium AudioWorklet, one-line pattern, callback | 115–119 µs | 86–89 µs |
| Chromium AudioWorklet, `light-orbit.mini`, callback | 147–162 µs | 111–115 µs |

Native rows are the minimum of four `render --out` runs. Node rows are the
minimum of five runs of 10,000 `player_process` calls after 1,500 uncounted
ones, with no recordings loaded. Chromium rows give the range of four medians
from two runs of the command below in each checkout, headless 159.0.8154.6
without an audio device. Underrun counts did not separate the builds, so this
does not show fewer audible interruptions.

```sh
MOONDSP_VIRTUAL_AUDIO=1 npm --prefix web/live run measure:playback -- chromium 48000 check
```

## The output did not change

WAV files and text reports matched byte for byte for the 15 scores in
`examples/`, both #740 scores, and a score whose sends pass through 0 while
its voices sound. So did the WAV files of the two example songs with
recordings. Scores that loop were rendered for 16 cycles. Wasm-GC output
matched for the first 8,000 blocks of the 18 scores. No recordings were loaded,
so `kalimba-garden.mini` and `voice-leading-ab.mini` were silent there.

These scores cannot check two rules, which have their own tests:

- No shipped sound has a shared body. Dropping the body from
  `VoicePool::may_sound` fails only the player test that listens after the
  last voice stops.
- A voice sending 0 used to put NaN on that bus when its dry sample
  overflowed, erasing the other voices' sends of that sample. It no longer
  does. The dry bus still counts the overflow, so the replaced-sample count is
  lower for such a block. This needs a voice's sample times its gain to exceed
  the largest Float, about 3.4e38.

## Allocations

`scripts/check-render-allocations.sh` counts Wasm-GC constructions per 1,000
blocks. Its ceilings now sit just above the new counts.

| Probe | Before | After |
|---|---:|---:|
| Silent pattern | 111,000 | 44,000 |
| Ended song | 111,000 | 44,000 |
| Release tail with signals | 113,000 | 52,000 |
| Active pattern | 115,106 | 59,038 |
| Active song | 113,205 | 51,441 |
| Active pattern with signals | 114,955 | 52,796 |

The native allocation check does not cover `VoicePool` or `Mixer` (#749).

## Rejected

- Skipping each send bus that no voice of a pool feeds. A prototype gained
  about 2% natively and 2–5% per Wasm-GC block, for a second copy of the send
  rule in the mixer. An independent rewrite around the same idea added a voice
  counter and a mask of written buses for 0.4–1.5%.
- Stopping the voice scan at the first sounding voice: 2.37 s against 2.36 s.
- Skipping a shared body once it is quiet. The body keeps its state, and a
  long delay can be silent for a block before its next echo.
