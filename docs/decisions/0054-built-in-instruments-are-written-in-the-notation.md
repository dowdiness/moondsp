# ADR-0054: Built-in instruments are written in the notation

- **Status:** Accepted
- **Date:** 2026-12-25
- **Related:** issue [#651](https://github.com/dowdiness/moondsp/issues/651),
  [ADR-0053](0053-instruments-are-written-above-the-score.md)

## Context

Mini had ten instruments. A score can define more, but an author first needs
some to play and to change. A player makes the voices of every instrument when it
starts, and in a browser all of them together could be at most 128, which the ten
and the sampler used up.

## Decision

1. **New built-in instruments are written in the instrument notation.** They are
   read once, when the sound bank is made, and an author can copy one.
2. **An instrument of a text takes the place of a built-in one with its name.** It
   plays the same as if there were no such built-in one, so a new built-in
   instrument does not change a text that has its own.
3. **The number of voices is not limited by the scores that a browser keeps.** A
   note reads the signals of the score that started it, and the browser has room
   for 131 scores. When notes of all of them still sound, the next score takes the
   room of one, and its notes go on with the last values of its signals.

## Alternatives considered

- **Fewer voices for each instrument.** The next instruments would meet the limit
  again, and chords would lose notes.
- **More room for scores.** It takes 96 KB for each voice, most of it for a case
  that needs 131 changes while every note still sounds.

## Consequences

- The audio program of the browser is larger, as it reads the notation when it
  starts.
- An instrument that a host adds in MoonBit and a sample of the author cannot be
  called, for example, `bell` or `crash` any more.
- A text can define 33 instruments with new names, no longer 51.
- `.attack`, `.release` and the other methods that shape a sound do nothing on
  the written instruments.
