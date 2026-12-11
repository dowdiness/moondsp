# Compiled DSP graphs

`graph` accepts a `Patch[K]` blueprint built with `Patch::build` or
`Patch::build_stereo` and compiles it into a reusable `AudioPatch[K]` runtime.
It analyzes and optimizes the graph once, compiles preallocated runtime state,
applies zero-allocation live controls, and supports block-boundary crossfade
replacement via `LivePatch[K]`.

## Architecture context

In moondsp's layered design, `graph` sits between authoring/voice orchestration
and low-level sample processing:

```text
[ mini ] (text notation)
   ↓
[ pattern / song ] (musical time & event streams)
   ↓
[ scheduler ] (event-to-voice scheduling)
   ↓
[ voice ] / [ engine ] (voice allocation & mixing)
   ↓
[ graph ] ← (topology analysis, optimization, compilation, hot-swap)
   ↓
[ dsp ] (primitive state & buffer processing)
```

- **Upstream consumers**: [`voice/`](../voice/) compiles patches into voice
  slots and applies pitch/gate controls; [`engine/`](../engine/) mounts and
  mixes independent patches; live editors use `Patch` and `LivePatch`.
- **Downstream dependencies**: [`dsp/`](../dsp/) executes individual sample
  operations.

## API quick reference

| Category | Types | Key operations |
|---|---|---|
| **Authoring** | `Patch`, `PatchBuilder`, `Signal`, `StereoSignal`, `GateSignal`, `NodeKind` | `Patch::build`, `Patch::build_stereo`, `PatchBuilder::param/gate/oscillator/sine/saw/square/triangle/adsr/noise/constant/sample_player/feedback/value`, `Signal::lowpass/highpass/bandpass/gain/delay/pan/clip/apply_envelope/bind`, `StereoSignal::mixdown` |
| **Audio Runtime** | `AudioPatch`, `Channels` | `AudioPatch(patch, context, channels?)`, `channels`, `process`, `left`, `right`, `reset`, `has_finished`, `rebind` |
| **Runtime Control** | `NodeParam`, `BindingMap`, `ParamHandle`, `GateHandle`, `ControlUpdate`, `ControlStatus`, `ValueRef` | `Patch::control`, `Patch::gate_control`, `Patch::value`, `set`, `set_handle`, `set_gate`, `apply`, `check`, `restart`, `value`, `last_rejection` |
| **Live Hot-Swap** | `LivePatch` | `LivePatch(patch, context, crossfade_samples?, channels?)`, `swap`, `process`, `set`, `set_handle`, `apply` |
| **Diagnostics & Errors** | `PatchError`, `PatchCompileError`, `LivePatchError`, `LivePatchSwapError`, `PatchRejection` | Structured rejection reporting using `Int32` authoring node indices; rejected audio-thread controls return a flat `ControlStatus` and `last_rejection()` names the offending key, node index, parameter, and value |

## Author, compile, process

The canonical pipeline is:

```text
Patch[K] (via Patch::build(...) or Patch::build_stereo(...))
  -> AudioPatch(patch, context, channels?)
  -> AudioPatch[K]
```

`Patch[K]` is the single immutable blueprint crossing between authoring and
runtime compilation; analyzed/optimized IR is maintained internally behind
`graph/internal/`. A patch without controls has type `Patch[Unit]` and compiles
directly with `AudioPatch(patch, context)`. Build a `Patch[K]` once, then reuse
it when creating multiple runtime instances such as the slots in a `VoicePool`.

```mbt check
///|
test "compile and process a mono graph" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    p.constant(0.5).gain(0.4)
  })
  let compiled = @graph.AudioPatch(patch, context)

  compiled.process()

  assert_true(compiled.left().all(sample => (sample - 0.2).abs() < 0.000001))
}
```

## Compilation failures

`Patch::build` (`PatchError`) validates bindings, cross-builder signal usage,
remap ranges, and sample-rate-independent parameter domains up front.
`AudioPatch(...)` (`PatchCompileError`) rejects rate-dependent failures such as
a filter cutoff at or above the Nyquist frequency, a delay line longer than
2^24 samples at the compile rate, or an explicit channel count mismatch.

```mbt check
///|
test "compile reports a cutoff above Nyquist" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    p.noise(seed=1U).lowpass(cutoff_hz=30000.0, q=0.707)
  })

  try @graph.AudioPatch(patch, context) catch {
    InvalidParamValue(_, _, _, value) => assert_eq(value, 30000.0)
    _ => assert_true(false)
  } noraise {
    _ => assert_true(false)
  }
}
```

## Runtime controls

Controls are addressed by key using `PatchBuilder::param`, `PatchBuilder::gate`,
`PatchBuilder::value`, and typed `ParamBind[K]` arguments on node constructors.
Each bound key
has a typed handle: resolve it once with `Patch::control` or
`Patch::gate_control` (or the runtime's `control` / `gate_control`) and write
via `set_handle` or a preallocated `ControlUpdate` batch with `apply`.

```mbt check
///|
test "retune a compiled graph" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.constant(1.0).gain(0.25, bind=@graph.ParamBind("level"))
  })
  let compiled = @graph.AudioPatch(patch, context)
  let level = patch.control("level").unwrap()
  let output = compiled.left()

  compiled.process()
  assert_true(output.all(sample => sample == 0.25))

  assert_true(compiled.set_handle(level, 0.75) is Applied)
  compiled.process()
  assert_true(output.all(sample => sample == 0.75))

  let batch : @graph.ControlUpdate[String] = @graph.ControlUpdate(capacity=1)
  ignore(batch.set(level, 0.5))
  assert_true(compiled.apply(batch) is Applied)
  compiled.process()
  assert_true(output.all(sample => sample == 0.5))
}
```

## Channels

Mono patches are built with `Patch::build` (returning a `Signal`) and stereo
patches with `Patch::build_stereo` (returning a `StereoSignal`). `left()` and
`right()` expose channel 0 and channel 1 as read-only `ArrayView[Float]` slices.
An owner that requires a specific channel count states it with `channels=`, and
compile rejects a mismatch with `WrongChannels`.

```mbt check
///|
test "compile a stereo graph" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build_stereo(p => {
    p.constant(1.0).pan(-1.0)
  })
  let compiled = @graph.AudioPatch(patch, context)
  assert_true(compiled.channels() is Stereo)

  compiled.process()

  assert_true(compiled.left().all(sample => sample > 0.99))
  assert_true(compiled.right().all(sample => sample.abs() < 0.000001))

  try @graph.AudioPatch(patch, context, channels=Mono) catch {
    WrongChannels(_, needed, got) =>
      assert_true(needed is Mono && got is Stereo)
    _ => assert_true(false)
  } noraise {
    _ => assert_true(false)
  }
}
```

## Phase modulation

```mbt check
///|
test "modulate a carrier's phase" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=64,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    let mod_osc = p.sine(p.constant(440.0))
    let index = mod_osc.gain(0.25, bind=@graph.ParamBind("index"))
    p.oscillator(p.constant(220.0), waveform=Sine, phase=index)
  })
  let compiled = @graph.AudioPatch(patch, context)
  assert_true(compiled.set("index", 0.5) is Applied)
  compiled.process()

  // The same operators, ticked directly.
  let modulator = @dsp.Oscillator()
  let carrier = @dsp.Oscillator()
  let step = (hz : Double) => @dsp.PhaseStep(hz, context.sample_rate())
  for i in 0..<64 {
    let offset = modulator.tick_sine(step=step(440.0)) * 0.5
    assert_eq(
      compiled.left()[i],
      carrier.tick_sine(step=step(220.0), phase_offset_turns=offset),
    )
  }
}
```

## Hot-swap

`LivePatch` stages one compatible replacement for the next `process` call via
`swap`. A positive `crossfade_samples` value uses an equal-power transition;
the default replaces the graph immediately.

```mbt check
///|
test "replace a graph at a block boundary" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let old_patch : @graph.Patch[Unit] = @graph.Patch::build(p => p.constant(0.25))
  let replacement : @graph.Patch[Unit] = @graph.Patch::build(p => {
    p.constant(0.75)
  })
  let hot_swap = @graph.LivePatch(old_patch, context)

  assert_true(
    try hot_swap.swap(replacement) catch {
      _ => false
    } noraise {
      _ => true
    },
  )
  hot_swap.process()

  assert_true(hot_swap.left().all(sample => sample == 0.75))
}
```

## Real-time boundary

Compilation, analysis, and graph replacement may allocate. `process` on an
`AudioPatch` or `LivePatch` operates on preallocated runtime state and renders
into the buffers it owns.

- [Technical reference](../docs/technical-reference.md#351-compiled-graph--runtime-control-surface)
- [Graph boundary ADR](../docs/decisions/0010-compiled-template-runtime-boundary.md)
- [External DSL lowering](../docs/external-dsl-lowering.md)
