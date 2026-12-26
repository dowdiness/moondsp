# ADR-0053: Instruments are written above the score and compiled to patches

- **Status:** Accepted. [ADR-0056](0056-sounds-are-written-as-mini-is.md) replaces points
  1, 3 and 4: the text is still one, but the score uses more than a name
- **Date:** 2026-12-25
- **Related:** issue [#651](https://github.com/dowdiness/moondsp/issues/651),
  [ADR-0010](0010-compiled-template-runtime-boundary.md),
  [ADR-0050](0050-every-sound-has-a-root-pitch.md)

## Context

A Mini score chooses from ten built-in instruments and some samples. A new one
had to be written in MoonBit and built into the host.

## Decision

1. **One text has the instruments and then the score.** Mini says when and how a
   sound is played, and an instrument says what it is. The two are read by
   different parsers. The score joins them by the instrument's name alone, and
   Mini does not change.
2. **An instrument becomes a `VoicePatch`.** The player renders it as it renders
   its own sounds, so nothing is interpreted while playing. What a patch cannot do
   is not in the notation.
3. **What the score decides for every sound is not written in an instrument.**
   Gain, pan, the filters of the score and the sends apply to all of them. An
   instrument therefore has no `note.gain`.
4. **An instrument must stop by itself.** Its output has to be 0 once its
   envelopes have ended. This is judged from how it is written: a product stops if
   one factor does, a sum if all its terms do, a filter if its input does. How
   long a filter then rings is up to its `q`, as in every other sound.
5. **Every mistake in an instrument has a place in the text**, also one that depends on the value
   of a param.

## Alternatives considered

- **Settings for the built-in instruments, but no notation.** It gives variants of
  ten sounds, not new ones.
- **Run the instrument sample by sample from a list of operations.** An example
  did this with free memory (`state`) and a body shared by the notes. It took
  about 3% of the time available for one struck plate, and an instrument as a
  patch takes about 0.2% for a note.
- **Let an instrument read its gain.** The gain would be applied twice, or every
  instrument would have to remember it.
- **A second file for the instruments.** A score could then not be sent, played or
  undone as one text.

## Consequences

- A text without instruments is read as before.
- A calculation with its own memory cannot be written yet.
- The browser editor needs the same reading before it can play such a text.
