# Polyphonic voice pools

`voice` turns a compiled mono graph template into a fixed-capacity polyphonic
instrument. Each slot owns its DSP runtime state. The pool starts notes, gates
envelopes, steals voices under load, pans and mixes active voices to stereo,
and reclaims finished releases.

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
| **Voice Pools** | `VoicePool`, `BoundVoicePool` | `VoicePool(...)`, `BoundVoicePool(...)`, `BoundVoicePool::set_template`, `VoicePool::process`, `BoundVoicePool::process_with_send` |
| **Note Lifecycle** | `VoiceHandle`, `VoiceState`, `NoteGate` | `VoicePool::note_on`, `BoundVoicePool::note_on`, `BoundVoicePool::note_on_graph_controls`, `VoicePool::note_off_result`, `BoundVoicePool::kill_result`, `BoundVoicePool::note_gate` |
| **Voice Control & Pan** | `BoundVoicePool`, `VoicePool` | `VoicePool::set_voice_pan_result`, `BoundVoicePool::set_voice_send_result`, `BoundVoicePool::apply_voice_control_result`, `BoundVoicePool::apply_voice_controls_result` |
| **Inspection & Safety** | `BoundVoicePool`, `VoicePool` | `VoicePool::active_voice_count`, `VoicePool::voice_state`, `VoicePool::last_sanitized_count` |
| **Errors** | `VoicePoolError`, `BoundVoicePoolError`, `VoiceControlError` | Rejection reporting for invalid max voices, orphan ADSR envelopes, compile failures, or stale `VoiceHandle` values |

## Create a voice pool

A voice template may contain any valid mono graph. Every authored `Adsr` must be
connected to the output; orphan envelopes are rejected because the pool gates
all surviving envelopes for each note.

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
        @graph.DspNode::adsr(
          attack_ms=0.0,
          decay_ms=0.0,
          sustain=1.0,
          release_ms=5.0,
        ),
      ),
      (
        "amp",
        @graph.DspNode::envelope_gain(input="osc", envelope="env", amount=0.25),
      ),
      ("out", @graph.DspNode::output("amp")),
    ]),
  )
  let pool = @voice.VoicePool(template, context, max_voices=4)
  let handle = pool.note_on([]).unwrap()
  let left = context.make_buffer()
  let right = context.make_buffer()

  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
  pool.process(context, left, right)
  assert_true(left.any(sample => sample != 0.0))
  assert_true(right.any(sample => sample != 0.0))

  assert_true(pool.note_off_result(handle) is Ok(_))
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Releasing)
}
```

`note_off_result` starts the envelope release. `kill_result` immediately returns
a slot to `Idle`; `note_off_all` and `kill_all` apply those behaviors to the
whole pool.

## Per-note graph controls

`VoicePool::note_on` accepts a transactional batch of `GraphControl` values.
Controls target named nodes in the template and are applied before its ADSR
gates open.

```mbt check
///|
test "set oscillator frequency for one voice" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let template = @graph.AnalyzedGraph::analyze(
    @graph.GraphDocument::of([
      ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Triangle, 220.0)),
      ("out", @graph.DspNode::output("osc")),
    ]),
  )
  let pool = @voice.VoicePool(template, context, max_voices=2)
  let handle = pool.note_on([
    @graph.GraphControl::set_param("osc", @graph.GraphParamSlot::Value0, 440.0),
  ])

  assert_true(handle is Some(_))
  assert_eq(pool.active_voice_count(), 1)
}
```

Invalid batches do not activate or partially configure a voice.

## Voice stealing and handles

Allocation follows three priorities:

1. an idle slot;
2. the oldest releasing voice;
3. the oldest active voice.

`VoiceHandle` combines a slot index with a generation. Reusing a stolen slot
increments its generation, so an old handle cannot release or modify the new
occupant.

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
  let pool = @voice.VoicePool(template, context, max_voices=1)
  let stale = pool.note_on([]).unwrap()
  let current = pool.note_on([]).unwrap()

  assert_true(stale != current)
  assert_true(
    pool.note_off_result(stale)
    is Err(@voice.VoiceControlError::InvalidVoiceHandle(_)),
  )
  assert_true(pool.voice_state(current) is @voice.VoiceState::Active)
}
```

Use the result-returning mutation methods when the host needs the rejection
reason. The deprecated Boolean wrappers collapse invalid and stale handles into
`false`.

## Bind pattern controls once

`BoundVoicePool` couples a `VoicePool` with a `ControlBindingMap` validated
against the same `AnalyzedGraph`. It converts named pattern controls into
graph controls without making the pattern layer know graph node names.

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
  let bindings = @graph.ControlBindingBuilder().bind(
    key=@control.Control::Note,
    node="osc",
    slot=@graph.GraphParamSlot::Value0,
  )
  let pool = @voice.BoundVoicePool(template, context, bindings, max_voices=4)
  let controls : Map[@control.Control, Double] = Map([(Note, 330.0)])
  let handle = pool.note_on(controls)

  assert_true(handle is Some(_))
  assert_eq(pool.active_voice_count(), 1)
}
```

`set_template` replaces the template and bindings transactionally. If graph or
binding validation fails, the previous pair remains active. Notes already
sounding keep their compiled graph and ADSR-name snapshot.
The graph built for template admission is retained for the next note. Binding
admission and template adoption do not compile that graph a second time.
Rejected note controls leave both sounding voices and the retained graph's
defaults unchanged.

Use `VoicePool` when the caller already produces `GraphControl` values. Use
`BoundVoicePool` at the pattern-to-audio boundary, where events carry named
control maps.

## Pan, send, and output

Both pools mix every mono voice into left and right output buffers using cached
equal-power pan gains. `set_voice_pan_result` changes one live voice.
`process_with_send` also writes a single post-pan stereo send; use
`set_voice_send_result` to set its normalized gain.

`process` clears and fills the destination buffers. After mixing, non-finite
samples are replaced with zero; `last_sanitized_count` reports the number
replaced during the most recent call.

## Gate timing

`BoundVoicePool::note_gate` lets the scheduler derive a physical gate duration
from named envelope controls. A `hold` control produces
`AfterSeconds(attack + hold)` only when attack, decay, sustain, and release are
all bound; each duration is taken to the nearest one its control admits.
Otherwise the event retains `EventEnd` timing.

Release processing continues after gate-off until the compiled graph reports
that the voice is finished.

## Real-time behavior

`VoicePool(...)` allocates every slot, mono scratch buffer, and initial compiled
graph before playback. With an unchanged template, an idle slot resets and
reuses its prepared graph.

After `set_template`, a note on a slot that still plays the old template takes
the template's prepared graph, and later ones compile the replacement lazily.
A rejected `note_on_graph_controls` batch changes no voice, so stealing never
compiles a spare graph.

Hosts with a fixed four-parameter layout resolve each parameter once with
`param_target(node, slot)` and start notes with `note_on_params4_id`. Each
value is taken to the nearest one its parameter accepts, so the call returns
a packed primitive handle, or a negative value only when a target belongs to
an earlier template. Keep template compilation and generic allocation paths
off the audio callback.

## Package boundary

`voice` owns polyphonic allocation, per-slot graph state, envelope lifecycle,
pan, and mixdown. It does not schedule musical time or interpret pattern arcs.

- [`graph/`](../graph/) — graph compilation and runtime controls.
- [`scheduler/`](../scheduler/) — pattern events, note expiry, and block timing.
- [Technical reference](../docs/technical-reference.md#353-pattern-to-dsp-control-binding)
- [Mini-to-graph boundary](../docs/mini-graph-authoring-boundary.md)
