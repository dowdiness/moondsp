# `dowdiness/moondsp/scheduler`

`scheduler` bridges musical scores to DSP voice pools with sample-accurate onset
and gate-off splitting on a shared `@transport.Clock`.

## Architecture

- **`PatternScheduler`**: The real-time, zero-allocation compiled scheduler used
  by `player`, `browser`, and `cli`. It renders compiled score programs
  (`ExecutableScore` / `Stream`), supports live replacement, tempo changes,
  and onset/signal observation without heap allocation on the audio thread.
- **`OfflineRenderer`**: A lightweight one-shot offline renderer for MoonBit
  `@pattern.PatternSnapshot`, `@score.Pattern`, and `@song.Song` values, used
  by `render::music`.
- **`compile_steps` / `compile_steps_auto`**: Compiles single-cycle
  `@pattern.Pat[T]` values into fixed `@transport.Steps[T]` tables for
  allocation-free `@transport.Track` playback.

## Transport

A cycle lasts four beats. At 120 BPM the clock advances half a cycle per second.
`@transport.Tempo(bpm)` accepts 0.001–1000 BPM and rounds to the nearest
0.001 BPM with ties upward. Sample rates are whole numbers from 1 through
384000 Hz. Blocks hold 1 through 65536 frames.

DSP processing splits at onsets and gate-offs. Boundaries round up to the first
sample at or after the musical instant. A fractional onset just before a block
ends carries cleanly into the next block.
