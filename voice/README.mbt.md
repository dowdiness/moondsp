# Polyphonic voice pools

`voice` turns a compiled mono graph template into a fixed-capacity polyphonic
instrument. Each slot owns its DSP runtime state. The pool starts notes, opens
and closes the gates its template binds, steals voices under load, pans and
mixes active voices to stereo, and reclaims finished releases.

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
  events to voice slots and coordinates gate durations via `BoundVoicePool::note_gate`;
  [`clap_engine/`](../clap_engine/) uses `BoundVoicePool` for polyphonic native synthesis.
- **Downstream dependencies**: [`graph/`](../graph/) provides the compiled
  synth templates and runtime controls; [`dsp/`](../dsp/) performs sample-level
  processing and stereo buffer mixing.

## API quick reference

| Category | Types | Key operations |
|---|---|---|
| **Voice Pools** | `BoundVoicePool` | `BoundVoicePool(...)`, `BoundVoicePool::set_template`, `BoundVoicePool::process`, `BoundVoicePool::process_with_send` |
| **Note Lifecycle** | `VoiceHandle`, `VoiceState`, `NoteGate` | `BoundVoicePool::note_on`, `BoundVoicePool::note_off`, `BoundVoicePool::kill`, `BoundVoicePool::note_gate` |
| **Voice Control & Pan** | `BoundVoicePool` | `BoundVoicePool::set_voice_pan`, `BoundVoicePool::set_voice_gain`, `BoundVoicePool::set_voice_send`, `BoundVoicePool::apply_voice_control`, `BoundVoicePool::apply_voice_controls`, `apply_controls_to_voices` |
| **Inspection & Safety** | `BoundVoicePool` | `BoundVoicePool::active_voice_count`, `BoundVoicePool::voice_state`, `BoundVoicePool::last_sanitized_count` |
| **Errors** | `VoicePoolError`, `VoiceControlError` | Rejection reporting for invalid max voices, ungated envelopes, compile failures, out-of-range values, or stale `VoiceHandle` values |

## Create a voice pool

A voice template may contain any valid mono graph. A note opens every gate its
template binds, whatever the key, and its release closes them; no value write
moves a gate. Every `Adsr` the output reaches must have a gate binding: the
pool rejects a template with an envelope no note would open.

```mbt check
///|
test "start, render, and release a voice" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=16,
  )
  let template = @graph.AnalyzedGraph::analyze(
    @graph.GraphDocument::of([
      ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Sine, 440.0)),
      (
        "env",
        @graph.DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.005),
      ),
      (
        "amp",
        @graph.DspNode::envelope_gain(input="osc", envelope="env", amount=0.25),
      ),
      ("out", @graph.DspNode::output("amp")),
    ]),
  )
  let template = @graph.BoundTemplate::of(template, [
    @graph.ControlBinding::gate(key=@control.Control::Note, node="env"),
  ])
  let pool = @voice.BoundVoicePool(template, context, max_voices=4)
  let no_controls : Map[@control.Control, Double] = Map([])
  let started = Ref(@voice.VoiceHandle::from_parts(slot=-1, generation=-1))
  assert_true(pool.note_on(no_controls, started) is None)
  let handle = started.val
  let left = context.make_buffer()
  let right = context.make_buffer()

  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
  pool.process(context, left, right)
  assert_true(left.any(sample => sample != 0.0))
  assert_true(right.any(sample => sample != 0.0))

  assert_true(pool.note_off(handle) is None)
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Releasing)
}
```

`note_on` writes the new voice's handle to the `Ref` it is given and returns
`None`, or returns why it rejects the note and claims nothing. `note_off`
starts the envelope release. `kill` immediately returns
a slot to `Idle`; `note_off_all` and `kill_all` apply those behaviors to the
whole pool.

## Voice stealing and handles

Allocation follows three priorities:

1. an idle slot;
2. the oldest releasing voice;
3. the oldest active voice.

`VoiceHandle` combines a slot index with a generation. Reusing a stolen slot
increments its generation, so an old handle cannot release or modify the new
occupant. A refused voice control returns a field-less `VoiceControlError`,
so refusing allocates nothing; `BoundVoicePool::last_rejection` reads the
handle, key, target and value off the audio thread.

```mbt check
///|
test "a stolen handle cannot control its replacement" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let template = @graph.AnalyzedGraph::analyze(
    @graph.GraphDocument::of([
      ("level", @graph.DspNode::constant(0.25)),
      ("out", @graph.DspNode::output("level")),
    ]),
  )
  let template : @graph.BoundTemplate[@control.Control] = @graph.BoundTemplate::of(
    template,
    [],
  )
  let pool = @voice.BoundVoicePool(template, context, max_voices=1)
  let no_controls : Map[@control.Control, Double] = Map([])
  let started = Ref(@voice.VoiceHandle::from_parts(slot=-1, generation=-1))
  ignore(pool.note_on(no_controls, started))
  let stale = started.val
  ignore(pool.note_on(no_controls, started))
  let current = started.val

  assert_true(stale != current)
  assert_true(
    pool.note_off(stale) is Some(@voice.VoiceControlError::InvalidVoiceHandle),
  )
  assert_true(
    pool.last_rejection()
    is Some(@voice.VoiceRejection::InvalidVoiceHandle(handle)) &&
    handle == stale,
  )
  assert_true(pool.voice_state(current) is @voice.VoiceState::Active)
}
```

## Bind pattern controls once

`BoundVoicePool` plays a `BoundTemplate`: an `AnalyzedGraph` and the
`ControlBindingMap` validated against it. Notes and live voice controls address
the template by key, so the pattern layer never knows graph node names.

```mbt check
///|
test "resolve a named control at note-on" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let template = @graph.AnalyzedGraph::analyze(
    @graph.GraphDocument::of([
      ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Saw, 220.0)),
      ("out", @graph.DspNode::output("osc")),
    ]),
  )
  let template = @graph.BoundTemplate::of(template, [
    @graph.ControlBinding::graph(
      key=@control.Control::Note,
      node="osc",
      param=@graph.GraphParam::Frequency,
    ),
  ])
  let pool = @voice.BoundVoicePool(template, context, max_voices=4)
  let started = Ref(@voice.VoiceHandle::from_parts(slot=-1, generation=-1))
  let controls : Map[@control.Control, Double] = Map([(Note, 330.0)])
  assert_true(pool.note_on(controls, started) is None)
  assert_eq(pool.active_voice_count(), 1)
  // A value outside its target's domain rejects the whole note.
  let infinite : Map[@control.Control, Double] = Map([(Note, 1.0 / 0.0)])
  assert_true(pool.note_on(infinite, started) is Some(Graph))
  assert_true(
    pool.last_rejection() is Some(Graph(InvalidParamValue(Note, _, _, _))),
  )
  assert_eq(pool.active_voice_count(), 1)
}
```

`set_template` replaces the bound template transactionally. It compiles every
voice's graph for the new template, so starting a note never compiles; if
validation or compilation fails, the previous template and bindings remain
active. Notes already sounding keep their compiled graph and its bindings.

`apply_voice_controls` and `apply_controls_to_voices` set a `ControlBatch`
staged by the pool's slots (`BoundVoicePool::slot`) on sounding voices: each
voice's graph checks the whole batch first, so a rejected batch changes no
voice. A voice still playing an earlier template reads the slots through its
own template's targets, and refuses a key that template does not bind
(`UnknownKey` in `last_rejection`). A value outside a target's domain,
voice-frame targets included, rejects the batch; the pool of the voice that
refused records why.

Each key whose note value varies keeps following its reader
(`ControlSource::reader`) while the voice sounds; `update_follows` applies the
readers. A read some target of its key refuses is not applied: the targets
keep their last value.

## Pan, send, and output

The pool mixes every mono voice into left and right output buffers using cached
equal-power pan gains. `set_voice_pan` changes one live voice, and
`set_voice_gain` its level. `process_with_send` also writes a single post-pan
stereo send; use `set_voice_send` to set its normalized gain. Each refuses a
value outside its parameter's range.

`process` clears and fills the destination buffers. After mixing, non-finite
samples are replaced with zero; `last_sanitized_count` reports the number
replaced during the most recent call.

## Gate timing

`BoundVoicePool::note_gate` lets the scheduler derive a physical gate duration
from named envelope controls. A `hold` control produces
`AfterSeconds(attack + hold)` only when attack, decay, sustain, and release are
all bound; it is `None`, a rejected note, when either duration lies outside
its control's domain. Otherwise the event retains `EventEnd` timing.

Release processing continues after gate-off until the compiled graph reports
that the voice is finished.

## Real-time behavior

`BoundVoicePool(...)` and `set_template` allocate every slot, mono scratch
buffer, and compiled graph before playback. A note resets and reuses its
slot's prepared graph, so `note_on` allocates nothing when its `ControlSource`
reads without allocating; a host may start notes on the audio callback from a
source over preallocated storage. `note_off` on a sounding voice allocates
nothing either. Keep template changes off the audio callback.

## Package boundary

`voice` owns polyphonic allocation, per-slot graph state, envelope lifecycle,
pan, and mixdown. It does not schedule musical time or interpret pattern arcs.

- [`graph/`](../graph/) — graph compilation and runtime controls.
- [`scheduler/`](../scheduler/) — pattern events, note expiry, and block timing.
- [Technical reference](../docs/technical-reference.md#353-pattern-to-dsp-control-binding)
- [Mini-to-graph boundary](../docs/mini-graph-authoring-boundary.md)
