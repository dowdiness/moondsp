# ADR-0035: A player's note instruments are graph templates

- **Status:** Accepted
- **Date:** 2026-11-29
- **Refines:** [ADR-0029](0029-platform-free-player.md) decision 1 (the sound
  set passes each instrument as a `NoteVoice`) and
  [ADR-0030](0030-players-accept-scores.md) decision 6 (`Sounds`)

## Context

`Sounds.drum` already gives each drum any `AnalyzedGraph`, but
`Sounds.instrument` returned a `NoteVoice`: a waveform, an envelope and two
filters that the player turned into one fixed 7-node graph with fixed control
bindings. An instrument could not be layered, clipped, delayed, or built from
any other graph.

## Decision

1. `player` has a `NoteTemplate`: an `AnalyzedGraph`, its
   `ControlBindingBuilder[@moondsp.Control]`, and its voice count.
   `Sounds.instrument` returns one, and each instrument's pool is a
   `BoundVoicePool` built from it, as a drum's is from its graph.
2. The bindings must bind `Note`, the MIDI note the scheduler sets, to the
   graph's pitch, and bind whichever other keys the instrument follows,
   including the voice-frame `Gain`, `Pan` and `Room`.
3. `NoteVoice` stays the standard instrument. `NoteVoice::template` builds
   exactly the graph and bindings the player built before, so every existing
   sound renders the same samples. It keeps `Note` bound directly to the
   oscillator's frequency, because a `constant -> oscillator_from` pitch path
   crackled on sustained browser notes.
4. The browser host takes `(@score.Instrument) -> NoteTemplate` and passes
   `@demo_templates.instrument_voice(i).template()`.

## Consequences

- A template is built per pool when the player is made, never on the render
  path.
- `ControlBindingBuilder::build` still refuses a key bound twice, so one key
  drives one node slot: a template cannot yet send `Note` to two oscillators,
  detune, or FM. Instruments are still the `@score.Instrument` constructors.
