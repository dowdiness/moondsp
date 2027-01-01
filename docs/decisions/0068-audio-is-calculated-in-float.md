# ADR-0068: Audio is calculated in Float

Accepted 2026-12-09 for signals, 2026-12-12 for voices, 2026-12-25 for filters · first recorded
in ADR-0042 and ADR-0044

**In short:** use `Float` for sound and `Double` to prepare values. This does not mean that
there is no `Double` while sound is rendered.

## Background

moondsp also runs on the Pico 2. Its processor has a full unit for `Float` only, and in the
program that was measured each operation on a `Double` called a library function.

One drum voice was measured on it at 32 kHz, in its slowest block:

| | Time per sample |
|---|---:|
| Voice in `Double` | 24.6 µs |
| The aim | 2.0 µs |
| Voice in `Float`, with the phase of [ADR-0069](0069-the-phase-of-an-oscillator-is-an-integer.md) | 2.083 µs |

## Decision

- Signals between parts are `Float`.
- Oscillators, envelopes, ramps and filters do their work for each sample in `Float`.
- `Double` stays where a value is prepared, such as a frequency or a time.
- A part may keep `Double` inside where it needs the precision, as the place in a recording does.
- There is one implementation, and no switch for the precision.

## Rejected

| Option | Why not |
|---|---|
| Keep everything in `Double` | Far too slow on the board |
| Use `Float` for all state | Slow oscillators stop, and the filter used before is not stable at a cutoff of 1 Hz |
| Choose the precision by a type parameter | More API and tests, and no need for two engines was shown |

## Impact

- Samples in a buffer take half the memory on native and WebAssembly.
- On the JavaScript backend the measured voice got 36% slower. The browser plays the
  WebAssembly program.
- CI fails if `Double` comes back into the
  [parts of the measured voice](../performance/float-study/voice-codegen.py).

## Open

- The aim of 2.0 µs is not met ([record](../performance/float-study/voice-dsp.md)).
- `DelayLine`, `Comb` and the reverb still calculate in `Double`, and a filter converts its
  cutoff with a division in `Double` for each sample. Unconfirmed: what these cost on a board.
- Unconfirmed: how much faster the voice is in a browser. It was measured in Node only.
