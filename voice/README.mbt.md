# Polyphonic voice pools

`voice` turns a compiled graph template into a fixed-capacity polyphonic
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
  `NoteOnResult` returned by `VoicePool::note_on`;
  [`clap_engine/`](https://github.com/dowdiness/moondsp/tree/main/clap_engine) uses `VoicePool` for polyphonic native synthesis.
- **Downstream dependencies**: [`graph/`](../graph/) provides the compiled
  synth templates and runtime controls; [`dsp/`](../dsp/) performs sample-level
  processing and stereo buffer mixing.

## API quick reference

| Category | Types | Key operations |
|---|---|---|
| **Voice Pools** | `VoicePool` | `VoicePool(...)`, `VoicePool::set_patch`, `VoicePool::process` |
| **Note Lifecycle** | `VoiceHandle`, `VoiceState`, `NoteOnResult` | `VoicePool::note_on`, `VoicePool::note_off`, `VoicePool::silence_voice`, `VoicePool::silence_all` |
| **Voice Control & Mixer** | `VoicePool`, `VoiceMixParam`, `VoiceControlHandle`, `VoiceControlBatch` | `VoicePool::control`, `VoicePool::set`, `VoicePool::apply`, `VoiceSelection::apply` |
| **Inspection & Safety** | `VoicePool` | `VoicePool::active_voice_count`, `VoicePool::voice_state`, `VoicePool::last_sanitized_count` |
| **Errors & Status** | `VoicePoolError`, `VoiceStatus` | Rejection reporting for invalid max voices, ungated envelopes, a `Gate` key bound to anything but gates, compile failures, out-of-range values, or stale `VoiceHandle` values |

## Create a voice pool

A voice template may contain a mono or stereo graph, with its envelopes' gates
bound under the key `Gate`; `voice_template_property_test.mbt` states which
templates a pool takes.

```mbt check
///|
test "start, render, and release a voice" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=16,
  )
  let template : @graph.Patch[@control.Control] = @graph.Patch::build(p => {
    let osc = p.oscillator(p.constant(440.0), waveform=Sine)
    let env = p.adsr(
      attack=0.0,
      decay=0.0,
      sustain=1.0,
      release=0.005,
      gate=p.gate(Gate),
    )
    osc.shaped_by(env, level=0.25)
  })
  let pool = @voice.VoicePool(template, context, max_voices=4, gate_key=Gate)
  let read = (m : Map[@control.Control, Double], k) => {
    match m.get(k) {
      Some(v) => @control.ControlValue(v)
      None => @control.ControlValue::absent()
    }
  }
  let no_controls : Map[@control.Control, Double] = Map([])
  guard pool.note_on(no_controls, value=read) is Started(handle) else {
    fail("note_on failed")
  }
  let left = context.make_buffer()
  let right = context.make_buffer()

  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
  pool.process(
    output=@dsp.MutStereoView(left=left.mut_view(), right=right.mut_view()),
  )
  assert_true(left.any(sample => sample != 0.0))
  assert_true(right.any(sample => sample != 0.0))

  assert_true(pool.note_off(handle) is Applied)
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Releasing)
}
```

`note_on` returns a `#valtype` `NoteOnResult` carrying `status`, `handle`, and
gate timing (`gate`, `seconds`) with no out-parameter and zero heap allocation
on native. `note_off` starts the envelope release. `silence_voice` immediately returns
a slot to `Idle`; `note_off_all` and `silence_all` apply those behaviors to the
whole pool.

A voice becomes available again when its envelopes are idle and both
channels have stayed quiet for one full block at the configured size.
Short reads count only the frames they actually render.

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
  let template : @graph.Patch[@control.Control] = @graph.Patch::build(p => {
    p.constant(0.25)
  })
  let pool = @voice.VoicePool(template, context, max_voices=1, gate_key=Gate)
  let read = (m : Map[@control.Control, Double], k) => {
    match m.get(k) {
      Some(v) => @control.ControlValue(v)
      None => @control.ControlValue::absent()
    }
  }
  let no_controls : Map[@control.Control, Double] = Map([])
  guard pool.note_on(no_controls, value=read) is Started(stale) else {
    abort("expected first voice to start")
  }
  guard pool.note_on(no_controls, value=read) is Started(current) else {
    abort("expected replacement voice to start")
  }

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

`VoicePool` plays a `Patch[@control.Control]`: a validated patch and its
control bindings. Notes and live voice controls address the patch by key, so
the pattern layer never knows internal node indices.

```mbt check
///|
test "resolve a named control at note-on" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let template : @graph.Patch[@control.Control] = @graph.Patch::build(p => {
    p.oscillator(p.param(Note, default=220.0), waveform=Saw)
  })
  let pool = @voice.VoicePool(template, context, max_voices=4, gate_key=Gate)
  let read = (m : Map[@control.Control, Double], k) => {
    match m.get(k) {
      Some(v) => @control.ControlValue(v)
      None => @control.ControlValue::absent()
    }
  }
  let controls : Map[@control.Control, Double] = Map([(Note, 330.0)])
  assert_true(pool.note_on(controls, value=read).is_started())
  assert_eq(pool.active_voice_count(), 1)
  // A value outside its target's domain rejects the whole note.
  let infinite : Map[@control.Control, Double] = Map([(Note, 1.0 / 0.0)])
  assert_true(pool.note_on(infinite, value=read) is PatchRejected)
  assert_true(
    pool.last_rejection() is Some(Patch(InvalidParamValue(key=Note, ..))),
  )
  assert_eq(pool.active_voice_count(), 1)
}
```

`set_patch` replaces the patch transactionally. It compiles every
voice's `PatchRuntime` for the new patch, so starting a note never compiles; if
validation or compilation fails, the previous patch and bindings remain
active. Notes already sounding keep their compiled `PatchRuntime` and its bindings.
To build first and change later, use `prepare_patch(patch)`, which leaves the pool as it
is, and then `install()` on what it gives.

`VoicePool::apply` and `VoiceSelection::apply` apply a `VoiceControlBatch`
staged by the pool's slots (`VoicePool::control`) on sounding voices: each
voice's patch checks the whole update first, so a rejected update changes no
voice. `VoiceControlBatch[K]` only accepts `VoiceControlHandle[K]` handles
resolved via `VoicePool::control(key)` (which returns `None` for the pool's
`gate_key`), so staged batches cannot target gates by construction: notes open
and close gates. A voice still playing an earlier template reads the handles
through its own template's targets, and refuses a key that template does not
bind (`UnknownKey` in `last_rejection`). A value outside a target's domain,
including mixer-strip parameters (`InvalidMixValue`), rejects the batch; the
pool of the voice that refused records why.

`note_on(..., follows?=...)` records every non-gate key for which `follows`
returns `true`. `VoicePool` retains no follow closures: callers push updates
with `push_follows(handle, source, value=...)` (per voice, returning `false`
once idle or stale) or `push_follows_all(source, value=...)` (shared across all
sounding voices, including release tails). Keys are sampled in voicing order; a
refused value leaves its targets unchanged. Stealing or silencing a voice clears
its tracked keys; a refused onset does not.

## Voice mixer strip, send, and output

`VoicePool` directly owns each voice's 5-parameter mixer strip (`Gain`, `Pan`,
`ReverbSend`, `DelaySend`, `Duck`), configured via optional key arguments on
`VoicePool(..., mix=VoiceMixKeys(gain?, pan?, reverb_send?, delay_send?,
duck?))`. A note's onset value or a live keyed write
updates them alongside patch parameters without polluting `graph/` with host
value cells. Mono output uses equal-power gains. Stereo output uses
linear balance with unity center and no crossfeed, even when left and right
happen to match. Passing optional `reverb_send~` and/or
`delay_send~` to `process` also accumulates post-pan stereo effect sends in the
same pass.

`process` adds the voices to the destination buffers, which the caller first
fills with 0; a pool with a shared body then replaces `output` with the body's
output. A voice with a send of 0 is not connected to that bus. Each voice's
graph replaces its own non-finite samples, the pool replaces the mix's, and a
shared body replaces its own; `last_sanitized_count` reports how many all of
them replaced during the most recent call.

## Gate timing

`note_on` also resolves a note's gate in its `NoteOnResult`.

Release processing continues after gate-off until the compiled graph reports
that the voice is finished.

## Real-time behavior

`VoicePool(...)` and `set_patch` allocate every slot, scratch
buffer, and compiled `PatchRuntime` before playback. A note resets and reuses its
slot's prepared patch, so `note_on` allocates nothing when its `value`/`reader`
callbacks read without allocating; a host may start notes on the audio callback
from a source over preallocated storage. `note_off` on a sounding voice allocates
nothing either. Keep patch changes off the audio callback.

## Package boundary

`voice` owns polyphonic allocation, per-slot graph state, envelope lifecycle,
pan, and mixdown. It does not schedule musical time or interpret pattern arcs.

- [`graph/`](../graph/) — graph compilation and runtime controls.
- [`scheduler/`](../scheduler/) — pattern events, note expiry, and block timing.
- [Technical reference](https://github.com/dowdiness/moondsp/blob/main/docs/technical-reference.md#353-pattern-to-dsp-control-binding)
- [Mini-to-graph boundary](https://github.com/dowdiness/moondsp/blob/main/docs/mini-graph-authoring-boundary.md)
