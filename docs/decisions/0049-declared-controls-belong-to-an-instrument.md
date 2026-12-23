# ADR-0049: A declared control belongs to one instrument

- **Status:** Accepted, except that drums have no declared controls.
  [ADR-0050](0050-every-sound-has-a-root-pitch.md) supersedes that: a drum is an
  instrument, and can declare them.
- **Date:** 2026-12-22

## Context

Each host instrument numbers the controls it declares from zero, and a score
kept only the number. A value could therefore reach an instrument it was not
written for. `.s("plate").param("hardness", 0.9).s("bell")` set the bell's
`shimmer`, because both were number 0, without checking its range.

## Decision

A declared control is identified by its instrument and its number. A sound bank
gives each instrument's declarations and voices that identity, so a score and
the voices it plays use the same key. Drums and samples have no declared
controls, even when they use an instrument's patch.

- A value reaches only notes that play its instrument.
- `.param` sets the control of that name on each instrument its notes may play.
  Instruments chosen by the last `.s` must accept the value. One left from an
  earlier `.s` is skipped if it cannot.
- A pattern built in MoonBit is checked like a text score: the instrument must
  declare the control, and the value must be in range.

## Alternatives considered

- **Refuse scores where a value could reach another instrument.** It would need
  every way a note can get its instrument, and could not judge patterns built
  in MoonBit.
- **Translate between two kinds of key while playing.** It would add work to
  every note and every moving control on the audio thread.

## Consequences

- `.s("plate bell").param("hardness", 0.9)` works although the two number
  `hardness` differently. It was refused before.
- A value that no note uses is not reported. Its `.param` is still part of the
  pattern, so it can affect random choices, as before.
- `Control::OnsetParam` and `Control::FollowParam` carry the instrument, which
  breaks code that builds or matches them.
