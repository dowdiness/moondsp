# ADR-0038: One control key drives several targets, each at its own scale

- **Status:** Accepted
- **Date:** 2026-11-30
- **Source:** PR #315
- **Supersedes in part:** [ADR-0035](0035-note-instruments-are-templates.md)
  (the consequence that one key binds one slot)
- **Refines:** [ADR-0003](0003-compiled-template-topology-artifact.md) check
  4 (`DuplicateKey`)

## Context

A key could bind one target (`DuplicateKey`), so a note instrument could not
send `Note` to two oscillators. Removing the check alone would not have been
enough. A sounding voice follows a varying control through one follower per
key (ADR-0019), and that follower held one target, so a second target would
have kept its onset value. And two oscillators at one pitch only layer:
detune and FM need each target at a fixed ratio of the pitch.

## Decision

1. **A graph target multiplies its converted value by a scale.** It takes
   `unit.convert(value) * scale`. One ratio expresses detune
   (2^(cents / 1200)), an FM modulator at ratio r, and that modulator's depth
   in Hz (r × index). Unit and scale belong to graph targets only
   (`ControlTarget::Graph(node~, slot~, unit~, scale~)`): a voice-frame gain,
   pan or send takes the score value as it is, because a ratio of a pan or a
   send means nothing.
2. **A key may bind any number of parameters, but not one parameter twice.**
   Binding the same parameter twice, whatever the scales, has no meaning, so
   it is refused (`DuplicateGraphBinding`, `DuplicateVoiceBinding`). A scale
   of zero, or one that is not finite, is refused too, because a default
   reads back through it.
3. **A voice still has one follower per key, and it sets every target of the
   key.** A key's value reaches all its targets at once, and signal
   observation, which reports each follower a voice has, sees each key once.
4. **A key's first binding is its primary target.** A key has one default
   value, so one target must provide it. The player binds a note
   instrument's pitch slot before the template's own controls, so the pitch
   slot is `Note`'s primary target and the extra targets follow it.

## Considered options

- **An offset in score units rather than a scale.** An offset of semitones
  detunes, but it cannot express an FM modulator's depth in Hz, which scales
  with the pitch. One scale covers all three cases.
- **Refusing two keys on one parameter as well.** Bindings have always
  allowed it, and nothing in this decision needs it refused.
- **One follower per target.** A voice would follow one bus several times,
  and signal observation would report one key once per target.

## Consequences

- Existing sounds render the same samples: every existing binding has scale
  1.0.
- FM needs a `constant -> oscillator_from` pitch path, which crackled on
  sustained browser notes (ADR-0035). FM is tested offline only, and no
  default sound uses FM or detune.
