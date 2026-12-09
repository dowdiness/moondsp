# ADR-0035: A player's note instruments are graph templates

- **Status:** Accepted. Its "one key binds one slot" consequence is
  superseded by [ADR-0038](0038-one-key-drives-several-targets.md).
- **Date:** 2026-11-29
- **Refines:** [ADR-0029](0029-platform-free-player.md) decision 1 (the sound
  set passes each instrument as a `NoteVoice`) and
  [ADR-0030](0030-players-accept-scores.md) decisions 6 (`Sounds`) and 7
  (`UnsupportedFormat`)

## Context

`Sounds.drum` already gives each drum any `AnalyzedGraph`, but
`Sounds.instrument` returned a `NoteVoice`: a waveform, an envelope and two
filters that the player turned into one fixed 7-node graph with fixed control
bindings. An instrument could not be layered, clipped, delayed, or built from
any other graph.

## Decision

1. `player` has a `NoteTemplate`: an `AnalyzedGraph`, where the note's pitch
   goes (`pitch_node`, `pitch_slot`), the instrument's own `controls` as
   immutable `@moondsp.ControlBinding[Control]` values, and its voice count.
   `Sounds.instrument` returns one, and each instrument's pool is a
   `BoundVoicePool` built from it, as a drum's is from its graph.
2. The player binds what every instrument has: `Note` (MIDI to Hz) to the
   pitch slot, and the voice-frame `Gain`, `Pan` and `Room`, as it does for
   drums. A template therefore cannot forget its pitch, and its `controls`
   describe only what is particular to its graph. Since one key binds one
   slot, `controls` cannot rebind those keys.
3. `NoteVoice` stays the standard instrument. `NoteVoice::template` builds
   exactly the graph and bindings, in the same order, that the player built
   before, so every existing sound renders the same samples. Its pitch stays
   on the oscillator's frequency, because a `constant -> oscillator_from`
   pitch path crackled on sustained browser notes.
4. `Player(ctx, sounds)` raises a `SetupError`, which replaces
   `UnsupportedFormat`. `InvalidDrum`, `InvalidInstrument` and
   `InvalidSampler` carry the sound and the pool's `BoundVoicePoolError`.
   `UnsupportedFormat` is the scheduler refusing the context's format.
   `DspContext` normalizes its format, so a pool's refusal is always the
   sound's own.
5. The browser host takes `(@sound.Instrument) -> NoteTemplate` and passes
   `@demo_templates.instrument_voice(i).template()`.

## Consequences

- A template is built per pool when the player is made, never on the render
  path. Its `controls` are plain values, so one template may serve several
  instruments.
- The pitch is always MIDI to Hz. An instrument whose pitch slot takes MIDI,
  as the sampler's does, needs a template field for the unit.
- `ControlBindingBuilder::build` still refuses a key bound twice, so a
  template cannot yet send `Note` to two oscillators, detune, or FM
  (superseded by ADR-0038). Instruments are still the `@sound.Instrument`
  constructors.
- Drums, instruments and the sampler still cross in three shapes: a graph, a
  template, and a parameter record.
