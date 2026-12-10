# CLAP synth engine

`clap_engine` provides the core polyphonic synthesizer engine backing moondsp's
native CLAP plugin prototype. It orchestrates a voice pool (`VoicePool`),
parameter management, note lifecycle tracking, voice stealing, and stereo
sample rendering without depending on host-specific C types.

## Architecture context

In moondsp's layered design, `clap_engine` sits between native host bindings
and the DSP graph / voice subsystem:

```text
[ moondsp_clap.c ] (C CLAP ABI plugin entry point)
   ↓
[ clap_host ] (flat primitive handle bridge)
   ↓
[ clap_engine ] ← (polyphonic CLAP synth engine, voice lifecycle, params)
   ↓
[ voice ] (VoicePool, voice allocation, stealing)
   ↓
[ graph ] (template compilation, live controls)
   ↓
[ dsp ] (oscillators, filters, envelopes, buffers)
```

- **Upstream consumers**: [`clap_host/`](../clap_host/) wraps this engine in
  a flat integer-handle C ABI for use by `moondsp_clap.c` / `clap_plugin/`.
- **Downstream dependencies**: [`voice/`](../voice/) manages polyphony and
  voice stealing; [`graph/`](../graph/) compiles and runs the default stereo
  synth template; [`dsp/`](../dsp/) executes sample-level DSP operations.

## API quick reference

| Category | Types / Constants | Key operations |
|---|---|---|
| **Lifecycle** | `ClapSynthEngine`, `ClapEngineError` | `ClapSynthEngine(...)`, error variants for sample rate, block size, voices |
| **Note Events** | `ClapSynthEngine` | `ClapSynthEngine::note_on`, `ClapSynthEngine::note_off`, `ClapSynthEngine::all_notes_off` |
| **Parameters** | `CLAP_PARAM_*`, `ClapSynthEngine` | `ClapSynthEngine::set_param`, `ClapSynthEngine::set_master_gain`, `ClapSynthEngine::set_voice_gain`, `ClapSynthEngine::set_cutoff_hz`, `ClapSynthEngine::set_resonance`, `ClapSynthEngine::set_pan` |
| **Audio Rendering** | `ClapSynthEngine` | `ClapSynthEngine::process`, `ClapSynthEngine::left_sample`, `ClapSynthEngine::right_sample` |
| **Template** | `default_synth_template` | Named six-node subtractive synth graph compiled for each voice |

## Initialize and render audio

Initialize an engine with the host's sample rate, maximum block capacity, and
voice count. The engine preallocates all buffers and voice slots up front.

```mbt check
///|
test "initialize clap synth engine and process audio" {
  let engine = @clap_engine.ClapSynthEngine(
    sample_rate=48000.0,
    max_block_size=128,
    max_voices=8,
  ) catch {
    _ => fail("failed to initialize clap engine")
  }

  // Before note events, processing produces silence
  assert_eq(engine.process(128), 128)
  assert_eq(engine.left_sample(0), 0.0)
  assert_eq(engine.right_sample(0), 0.0)

  // Trigger a note and process
  assert_true(engine.note_on(note_id=1, key=69, velocity=1.0))
  assert_eq(engine.process(128), 128)
  assert_true(engine.left_sample(0) != 0.0 || engine.right_sample(0) != 0.0)

  // Release note
  assert_true(engine.note_off(note_id=1, key=69))
}
```

## Note lifecycle and wildcards

CLAP note events specify both a `note_id` (a host-assigned tracking id) and a
MIDI `key` (0–127). The engine supports standard CLAP wildcard conventions:

- `note_off(note_id=X, key=Y)`: matches exact note id and key.
- `note_off(note_id=-1, key=Y)`: wildcard note id; releases all active notes
  matching `key`.
- `note_off(note_id=-1, key=-1)`: full wildcard; releases all currently held
  notes across all keys.

## Host parameters as buses

Voice gain, cutoff, resonance, and pan are control buses (ADR-0019): a
parameter change only stores the host's value, and at the start of each
rendered span every sounding voice reads the buses it follows, including
voices in their release tail. The engine is an ordinary bound instrument: its
template binds the note's MIDI key to the oscillator's pitch and the envelope's
gate, voice gain to the envelope gain, cutoff and resonance to the filter, and
pan to the voice frame. A note starts with `VoicePool::start_note` through a
control source over the buses, so it follows them from its onset; its velocity
is a constant on its voice-frame gain. Master gain scales the summed output.

## Out-of-range host values are rejected

The engine never clamps or substitutes a host value. Each parameter accepts
the range the plugin declares to the host:

| Parameter | Range |
|---|---|
| Master gain, voice gain | 0 to 4 |
| Cutoff | 20 to 20000 Hz, and below the Nyquist frequency |
| Resonance | 0.05 to 32 |
| Pan | -1 to 1 |

A value outside its range, or a non-finite one, leaves the parameter
unchanged and the setter returns `false`. A note-on whose velocity is
outside 0 to 1 returns `false` and leaves any note on that key sounding.
`process(n)` renders nothing for `n` outside 1 to `max_block_size`: it
returns 0 and every sample reads 0.

```mbt check
///|
test "out-of-range host values leave the engine unchanged" {
  let engine = @clap_engine.ClapSynthEngine(max_block_size=128) catch {
    _ => fail("failed to initialize clap engine")
  }
  assert_true(engine.set_param(@clap_engine.CLAP_PARAM_PAN, 0.5))
  assert_true(!engine.set_param(@clap_engine.CLAP_PARAM_PAN, 2.0))
  assert_eq(engine.pan(), 0.5)
  assert_true(!engine.note_on(note_id=1, key=60, velocity=1.5))
  assert_eq(engine.process(256), 0)
}
```

## Real-time allocation rule

`ClapSynthEngine::process` reuses preallocated scratch and voice buffers. It
does not allocate memory, resize collections, or trigger garbage collection
during audio block processing.
