# ADR-0050: Every sound has a root pitch, and `s` plays it there

- **Status:** Accepted
- **Date:** 2026-12-23
- **Supersedes:** the `Drum` type and the `Hit` case of
  [ADR-0022](0022-score-events-carry-their-sound.md) Decision 1, what `s` and
  `.s` accept in [ADR-0026](0026-sample-playback.md) Decision 3, and the rule
  for drums in [ADR-0049](0049-declared-controls-belong-to-an-instrument.md)

## Context

ADR-0022 had two closed sets of built-in sounds: drums without a pitch, and
instruments with one. Since hosts can add instruments
([#669](https://github.com/dowdiness/moondsp/issues/669)), `Drum` has stood for
two unrelated facts, "has no pitch" and "is built in". A host's own hi-hat is
one and not the other, so a score had to write a note it never used:
`note("c4*8").s("tick")`.

Drums are played by the same patches, voice pools and controls as instruments.
Samples already have a root pitch, where `s("ping")` plays them.

## Decision

> `s("name")` plays a sound at its root pitch. `note("…")` chooses the pitch.

- The five drums are instruments. `Drum` and `Sound::Hit` are removed. A sound
  is an instrument or a sample, at a pitch.
- Every instrument has a root pitch, as every sample does: C2 for `bass`, and C4
  for the others unless the host chooses one with `root`.
- `s` and `.s` accept the same names. In MoonBit, `@score.sound` is `s`, and
  takes a name or a sound of the host's catalog, with an optional pitch.
- `.s` still applies to notes only. `s` has already chosen the sound.
- Whether an instrument follows the pitch is read from its patch, which binds
  `Note` or does not. It decides two things only, both for a sound written with
  `s`: an onset of one that does not follow it reports no pitch, and
  `.transpose` refuses it. Two catalogs that differ only here match, so a
  catalog written by hand, which cannot know, plays but does not refuse.
- `.param` after `s` sets the control on each sound that declares it and skips
  the others, so a drum beside a host's instrument is no mistake. If none
  declares it, that is one.

## Alternatives considered

- **Keep hits and notes apart, and let both take any instrument.** Nothing that
  plays a sound needs the difference. It would only let `s("bass")` be refused,
  to catch a forgotten `note(…)`. `s("piano_c2")` is not refused.
- **Make the pitch of an event optional.** Every reader would have to resolve
  it. The pattern keeps "no pitch was written" already, so a later rule can
  still use it.
- **Accept in `s` only instruments that ignore the pitch.** One name would then
  work or not depending on the inside of a patch.
- **Keep `Drum` as a list of names for hosts.** `hit(Kick)` stays short, but a
  host's own drum again needs another function.

SFZ describes a drum the same way, as a region whose `pitch_keytrack` is 0, and
Strudel gives each synthesizer its own default note.

## Consequences

- Scores that played before sound the same, and random choices do not move.
- `s("bass")` was a mistake and now plays C2.
- MoonBit code changes. `@score.hit(Kick)` and `@score.sample("ping")` become
  `@score.sound("bd")` and `@score.sound("ping")`. `Sounds` is built from one
  function for all ten built-in instruments.
- A host's drum patch that binds `Note` now receives the root pitch. It used to
  keep the default written in the patch.
- Drums take the first instrument numbers, so the numbers of the others move.
