# Polyphonic voice pools

`voice` turns a compiled mono graph template into a fixed-capacity polyphonic
instrument. Each slot owns its DSP runtime state. The pool starts notes, opens
and closes their gates through the key `Gate`, steals voices under load, pans
and mixes active voices to stereo, and reclaims finished releases.

## Architecture context

In moondsp's layered design, `voice` bridges musical note/event scheduling with
compiled DSP graph execution:

```text
[ mini ] (text notation)
   ↓
[ pattern / song ] (musical time & event streams)
   ↓
[ scheduler ] (event-to-voice scheduling)
   ↓
[ voice ] ← (polyphonic allocation, stealing, envelope lifecycle, pan/mix)
   ↓
[ graph ] (topology validation & compilation)
   ↓
[ dsp ] (primitive state & buffer processing)
```

- **Upstream consumers**: [`scheduler/`](../scheduler/) routes pattern note
  events to voice slots and reads each note's gate duration from the
  `StartedNote` that `VoicePool::start_note` fills;
  [`clap_engine/`](../clap_engine/) uses `VoicePool` for polyphonic native synthesis.
- **Downstream dependencies**: [`graph/`](../graph/) provides the compiled
  synth templates and runtime controls; [`dsp/`](../dsp/) performs sample-level
  processing and stereo buffer mixing.

## API quick reference

| Category | Types | Key operations |
|---|---|---|
| **Voice Pools** | `VoicePool` | `VoicePool(...)`, `VoicePool::set_patch`, `VoicePool::process` |
| **Note Lifecycle** | `VoiceHandle`, `VoiceState`, `StartedNote`, `NoteGate` | `VoicePool::start_note`, `VoicePool::note_off`, `VoicePool::silence_voice`, `VoicePool::silence_all` |
| **Voice Control & Frame** | `VoicePool`, `VoiceParam` | `VoiceParam::binding`, `VoicePool::set`, `VoicePool::apply`, `VoiceSelection::apply` |
| **Inspection & Safety** | `VoicePool` | `VoicePool::active_voice_count`, `VoicePool::voice_state`, `VoicePool::last_sanitized_count` |
| **Errors & Status** | `VoicePoolError`, `VoiceStatus` | Rejection reporting for invalid max voices, ungated envelopes, a `Gate` key bound to anything but gates, compile failures, out-of-range values, or stale `VoiceHandle` values |

## Create a voice pool

A voice template may contain any valid mono graph, with its envelopes' gates
bound under the key `Gate`; `voice_template_property_test.mbt` states which
templates a pool takes.

```mbt check
///|
test "start, render, and release a voice" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=16,
  )
  let template = @graph.Patch([
    ("osc", @graph.Node::oscillator(@dsp.Waveform::Sine, 440.0)),
    (
      "env",
      @graph.Node::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.005),
    ),
    (
      "amp",
      @graph.Node::envelope_gain(input="osc", envelope="env", amount=0.25),
    ),
    ("out", @graph.Node::output("amp")),
  ])
  let template = template.with_controls([
    @graph.Binding::gate(key=@control.Control::Gate, node="env"),
  ])
  let pool = @voice.VoicePool(template, context, max_voices=4)
  let no_controls : Map[@control.Control, Double] = Map([])
  let started = @voice.StartedNote()
  assert_true(pool.start_note(no_controls, into=started) is Applied)
  let handle = started.handle()
  let left = context.make_buffer()
  let right = context.make_buffer()

  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
  pool.process(context, output=@dsp.StereoBuffer(left~, right~))
  assert_true(left.any(sample => sample != 0.0))
  assert_true(right.any(sample => sample != 0.0))

  assert_true(pool.note_off(handle) is Applied)
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Releasing)
}
```

`start_note` writes the new voice's handle and gate to the `StartedNote` it is
given and returns `None`, or returns why it rejects the note and claims
nothing. `note_off` starts the envelope release. `silence_voice` immediately returns
a slot to `Idle`; `note_off_all` and `silence_all` apply those behaviors to the
whole pool.

## Voice stealing and handles

Allocation follows three priorities:

1. an idle slot;
2. the oldest releasing voice;
3. the oldest active voice.

`VoiceHandle` combines a slot index with a generation. Reusing a stolen slot
increments its generation, so an old handle cannot release or modify the new
occupant. A voice control returns a field-less `VoiceStatus` (`Applied` on success, or a refusal variant),
so refusing allocates nothing; `VoicePool::last_rejection` reads the
handle, key, target and value off the audio thread.

```mbt check
///|
test "a stolen handle cannot control its replacement" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let template = @graph.Patch([
    ("level", @graph.Node::constant(0.25)),
    ("out", @graph.Node::output("level")),
  ])
  let template : @graph.Patch[@control.Control] = template.with_controls([])
  let pool = @voice.VoicePool(template, context, max_voices=1)
  let no_controls : Map[@control.Control, Double] = Map([])
  let started = @voice.StartedNote()
  ignore(pool.start_note(no_controls, into=started))
  let stale = started.handle()
  ignore(pool.start_note(no_controls, into=started))
  let current = started.handle()

  assert_true(stale != current)
  assert_true(pool.note_off(stale) is @voice.VoiceStatus::InvalidVoiceHandle)
  assert_true(
    pool.last_rejection()
    is Some(@voice.VoiceRejection::InvalidVoiceHandle(handle)) &&
    handle == stale,
  )
  assert_true(pool.voice_state(current) is @voice.VoiceState::Active)
}
```

## Bind pattern controls once

`VoicePool` plays a `Patch[@control.Control]`: a validated mono patch and its
control bindings. Notes and live voice controls address the patch by key, so
the pattern layer never knows internal node names.

```mbt check
///|
test "resolve a named control at note-on" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let template = @graph.Patch([
    ("osc", @graph.Node::oscillator(@dsp.Waveform::Saw, 220.0)),
    ("out", @graph.Node::output("osc")),
  ])
  let template = template.with_controls([
    @graph.Binding::param(
      key=@control.Control::Note,
      node="osc",
      param=@graph.NodeParam::Frequency,
    ),
  ])
  let pool = @voice.VoicePool(template, context, max_voices=4)
  let started = @voice.StartedNote()
  let controls : Map[@control.Control, Double] = Map([(Note, 330.0)])
  assert_true(pool.start_note(controls, into=started) is Applied)
  assert_eq(pool.active_voice_count(), 1)
  // A value outside its target's domain rejects the whole note.
  let infinite : Map[@control.Control, Double] = Map([(Note, 1.0 / 0.0)])
  assert_true(pool.start_note(infinite, into=started) is PatchRejected)
  assert_true(
    pool.last_rejection() is Some(Patch(InvalidParamValue(Note, _, _, _, ..))),
  )
  assert_eq(pool.active_voice_count(), 1)
}
```

`set_patch` replaces the patch transactionally. It compiles every
voice's `AudioPatch` for the new patch, so starting a note never compiles; if
validation or compilation fails, the previous patch and bindings remain
active. Notes already sounding keep their compiled `AudioPatch` and its bindings.

`VoicePool::apply` and `VoiceSelection::apply` apply a `ControlUpdate`
staged by the pool's slots (`VoicePool::slot`) on sounding voices: each
voice's patch checks the whole update first, so a rejected update changes no
voice. A batch that writes the template's `Gate` slot is refused as
`UnknownKey(Gate, entry=Some(index))` in `last_rejection`: notes open and
close gates. A voice still playing an earlier template reads the slots through its
own template's targets, and refuses a key that template does not bind
(`UnknownKey` in `last_rejection`). A value outside a target's domain,
voice-frame cells included, rejects the batch; the pool of the voice that
refused records why.

Each key whose note value varies keeps following its reader
(`ControlSource::reader`) while the voice sounds; `update_follows` applies the
readers. A read some target of its key refuses is not applied: the targets
keep their last value.

## Voice frame, send, and output

The frame's parameters, gain, pan and send, are cells of the voice's graph
(`VoiceParam::binding(key)` binds a key to one), so a note's onset value or a
live keyed write sets them like any other target. The pool caches the
equal-power gains of each voice's pan and recomputes them only when the pan
moves. Passing optional `reverb_send~` and/or `delay_send~` to `process` also
accumulates post-pan stereo effect sends in the same pass.

`process` clears and fills the destination buffers. Each voice's graph
replaces its own non-finite samples, and after mixing the pool replaces the
mix's; `last_sanitized_count` reports how many both replaced during the most
recent call.

## Gate timing

`start_note` also resolves a note's gate into its `StartedNote`.

Release processing continues after gate-off until the compiled graph reports
that the voice is finished.

## Real-time behavior

`VoicePool(...)` and `set_patch` allocate every slot, mono scratch
buffer, and compiled `AudioPatch` before playback. A note resets and reuses its
slot's prepared patch, so `start_note` allocates nothing when its `ControlSource`
reads without allocating; a host may start notes on the audio callback from a
source over preallocated storage. `note_off` on a sounding voice allocates
nothing either. Keep patch changes off the audio callback.

## Package boundary

`voice` owns polyphonic allocation, per-slot graph state, envelope lifecycle,
pan, and mixdown. It does not schedule musical time or interpret pattern arcs.

- [`graph/`](../graph/) — graph compilation and runtime controls.
- [`scheduler/`](../scheduler/) — pattern events, note expiry, and block timing.
- [Technical reference](../docs/technical-reference.md#353-pattern-to-dsp-control-binding)
- [Mini-to-graph boundary](../docs/mini-graph-authoring-boundary.md)
