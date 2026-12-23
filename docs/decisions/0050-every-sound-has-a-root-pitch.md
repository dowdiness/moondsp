# ADR-0050: Every sound has a root pitch, and `s` plays it there

- **Status:** Accepted
- **Date:** 2026-12-23
- **Supersedes:** the closed `Drum`, `Instrument` and `Sample` types and the
  `Hit` case of [ADR-0022](0022-score-events-carry-their-sound.md) Decision 1,
  what `s` and `.s` accept in [ADR-0026](0026-sample-playback.md) Decision 3,
  and in [ADR-0049](0049-declared-controls-belong-to-an-instrument.md) the rule
  for drums and which instruments must accept a `.param`

## Context

ADR-0022 had two closed sets of built-in sounds: drums without a pitch, and
instruments with one. Since hosts can add instruments
([#669](https://github.com/dowdiness/moondsp/issues/669)), `Drum` has stood for
two unrelated facts, "has no pitch" and "is built in". A host's own hi-hat is
one and not the other, so a score had to write a note it never used:
`note("c4*8").s("tick")`.

Drums, instruments and samples are all named in a catalog, chosen by a score and
played at a pitch. Only the player needs to know what makes them sound.

## Decision

> `s("name")` plays a sound at its root pitch. `note("…")` chooses the pitch.
> `.s("name")` replaces the sound and keeps the pitch.

- A `Sound` is what a score names: a name, a root pitch and a place in a
  catalog. The built-in ones are values such as `@sound.kick`, and mean the same
  in every bank.
- Everything else is in the catalog's entry for the sound, not in the sound: its
  description, the declared controls in an `Instrument`, the waveform in a
  `Sample`. A loader takes a `Sample`, so it cannot be given an instrument.
- An event is a `Note`: a sound at a pitch. There is no event without a pitch.
  An onset reports the pitch also when the voice ignores it.
- The root pitch is C2 for `bass`, the recorded pitch for a sample, and C4 for
  the others unless the host chooses one with `root`.
- No rule depends on which sound it is. `s` and `.s` accept every name, on any
  pattern. `.transpose` shifts every event.
- `.param` sets the control on each sound that declares it and leaves the
  others. If none of the sounds declares it, that is a mistake. The sounds are
  those written before it, except where a later `.s` without rests replaces them.
  When they play is not considered, because what follows `.param` can change it.
- `@score.sound("bd")` finds a sound by its name and can fail. `@score.play`
  takes the sound itself, which is how a score plays a host's own. A bank plays
  it if it has an equal sound in the same place.
- A control in a score keeps its sound and its declaration, because its number
  means another control in another bank. A bank whose sound does not declare the
  same one refuses the score.
- Which sounds are drums is a choice of the editor, for its step matrix, colours
  and tabs. The score language does not know.

## Alternatives considered

- **Refuse an operation that cannot be heard**, such as `s("bd").transpose(3)`,
  by reading from the patch whether it follows the pitch. A score would then be
  valid or not depending on the inside of a patch, and a catalog written by hand
  could not tell.
- **Make the pitch of an event optional.** Every reader would have to resolve
  it, to the same root pitch.
- **Refuse `.s` after `s`**, to catch a sound chosen twice. The outer `.s` wins
  over an inner one already, so this would be the one exception.
- **Keep instruments and samples as two types in a score.** Every score would
  match on them, though only the player treats them differently.
- **Keep the controls in the sound.** The same sound would be a different value
  after its patch is replaced, and `==` could not say whether a bank has it.

SFZ describes a drum as a region whose `pitch_keytrack` is 0, and Strudel gives
each synthesizer its own default note.

## Consequences

- Scores that played before still play, and sound the same, except that
  `s("bd?")` and `.degradeBy` after `s("…")` drop other events: the drops are
  drawn from what an event plays, and that is now written the same for every
  sound.
- `.param` used to leave out an instrument written before a later `.s` with rests
  or `?` when it could not take the value. That is now a mistake, even if the
  rests never let it play, as in `note("60").s("soft").s("loud ~")`.
- `s("bass")` was a mistake and now plays C2.
- A host's drum patch that binds `Note` now receives the root pitch. It used to
  keep the default written in the patch.
- Replacing the patch of a sample is an error when it runs, the one for a sound
  that the bank does not have.
