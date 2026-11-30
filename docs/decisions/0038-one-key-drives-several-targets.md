# ADR-0038: One control key drives several targets, each at its own scale

- **Status:** Accepted
- **Date:** 2026-11-30
- **Supersedes in part:** [ADR-0035](0035-note-instruments-are-templates.md)
  (the consequence that one key binds one slot)
- **Refines:** [ADR-0003](0003-compiled-template-topology-artifact.md) check
  4 (`DuplicateKey`)

## Context

`ControlBindingBuilder::build` refused a key bound twice (`DuplicateKey`), so
a note instrument could not send `Note` to two oscillators. Removing the check
alone would not have been enough. A sounding voice follows a varying control
through one follower per key (ADR-0019), and that follower held one target,
so a second target would have kept its onset value. And two oscillators at one
pitch only layer: detune and FM need each target at a fixed ratio of the
pitch.

## Decision

1. **A graph target has a unit and a scale; a voice-frame target has
   neither.** `ControlTarget` is `Graph(node~, slot~, unit~, scale~)` or
   `Voice(param)`, and `ControlBinding` is just `{ key, target }`. A graph
   parameter takes `unit.convert(value) * scale`, and its default reads back
   as `unit.invert(default / scale)`. A voice-frame parameter (`Gain`, `Pan`,
   `Send`) takes the score value as it is. One ratio covers detune
   (2^(cents / 1200)), an FM modulator at ratio r, and its depth in Hz
   (r × index). `ControlBindingBuilder::bind` takes `unit` and `scale`
   (defaults `Linear` and 1.0). A graph scale that is zero or not finite is
   `InvalidScale(key)`.
2. **A key may bind any number of parameters.** `DuplicateKey(key)` becomes
   `DuplicateGraphBinding(key, node, slot)` and
   `DuplicateVoiceBinding(key, param)`, refused only when a key binds the
   same parameter twice, whatever the units and scales. The error names the
   parameter, which is all the check compares. Two different keys on one
   parameter stay allowed, as before.
3. **The validated map groups each key's bindings.** `ControlBindingMap`
   groups them when it is built, and `bindings(key)` returns that group in
   binding order, or `None` when the key is unbound, without allocating.
   `BoundVoicePool::bindings(key)` returns the same.
4. **One follower per key sets every target.** A `VoiceFollower` holds its
   key's group from the map, and `update_follows` sets each target in binding
   order. A voice still has one follower per key, so signal observation sees
   each key once.
5. **A key's first binding is its primary target.** `default_value(key)`
   reads it. The player binds a note instrument's pitch slot before the
   template's `controls`, so the pitch slot is `Note`'s primary target and
   further `Note` targets in `controls` follow it.
6. `ControlBindingBuilder::add(binding)` adds a `ControlBinding`, so the
   player passes a template's `controls` as they are. Removing the builder
   in favour of `Array[ControlBinding]` is issue #314.

## Consequences

- Existing sounds render the same samples: every existing binding has scale
  1.0 and x × 1.0 is x. A note instrument's pitch now binds before its
  envelope and filter keys, which set other nodes, so the order of those
  parameter changes does not change the sound.
- FM needs a `constant -> oscillator_from` pitch path, which crackled on
  sustained browser notes (ADR-0035). It is tested offline only, and no
  default sound uses FM or detune.
- Drums and the sampler still cross as a graph and a parameter record; making
  them templates is separate work.
