# ADR-0069: The phase of an oscillator is an integer

Accepted 2026-12-12 · first recorded in ADR-0044

**In short:** an oscillator counts its place in the wave with a 32-bit integer. Only the
sound that it reads there is a `Float`.

## Background

An oscillator adds a step to its phase for each sample. [ADR-0068](0068-audio-is-calculated-in-float.md)
avoids `Double`, but `Float` loses a small step: at 48 kHz and half a turn, the step of a 1 mHz
oscillator does not move the phase at all ([record](../performance/float-study/README.md)).

## Decision

- The phase is an unsigned 32-bit fraction of a turn, which wraps by overflow.
- The step is a signed 32-bit integer of the same unit.

## Rejected

| Option | Why not |
|---|---|
| Phase in `Float` | Slow oscillators stop, and at 20 Hz the pitch is up to 0.06 cent off |
| Phase in `Double`, the rest in `Float` | The wave is as exact, but a sine took 0.69 µs on a Pico 2 and not 0.33 |

## Impact

- Adding steps loses nothing.
- A frequency is cut down to a multiple of 11.2 µHz at 48 kHz, so an oscillator is up to that
  much slow. One below it stands still.
- A frequency that is read back can differ a little from the one that was given.

## Open

Nothing is recorded.
