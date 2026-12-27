# ADR-0055: Built-in instruments are written in the notation

- **Status:** Accepted. Since [ADR-0056](0056-sounds-are-written-as-mini-is.md),
  `.attack`, `.hold` and `.release` change the sounds that have an `envelope`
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
2. **A sound of your own comes before a built-in one with its name.** This holds
   for an instrument of a text, a sample of a project and an instrument that a host
   adds. A new built-in sound then changes nothing for them. Two sounds of your own
   need different names.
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
- Your own `triangle` is what a `note` without `.s` plays, and your own `bd`,
  an instrument or a sample, is what turns down the notes with `.duck`.
- A text can define 33 instruments, no longer 51.
- `.attack`, `.release` and the other methods that shape a sound do nothing on
  the written instruments.
