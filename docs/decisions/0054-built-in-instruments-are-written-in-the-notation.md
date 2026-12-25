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
2. **An instrument of a text takes the place of a built-in one with its name.** A
   new built-in sound then never breaks a text written before it.
3. **The number of voices is not limited by the scores that a browser keeps.** A
   note reads the signals of the score that started it, and the browser has room
   for 131 scores. When a new one needs the room of one that still sounds, the notes
   of the oldest go on with the last values of its signals.

## Alternatives considered

- **Fewer voices for each instrument.** The next instruments would meet the limit
  again, and chords would lose notes.
- **More room for scores.** It takes 96 KB for each voice, most of it for a case
  that needs 131 changes while every note still sounds.

## Consequences

- The audio program of the browser is larger, as it reads the notation when it
  starts.
- A host that adds an instrument called, for example, `bell` in MoonBit has to
  choose another name.
- `.attack`, `.release` and the other methods that shape a sound do nothing on
  the written instruments.
