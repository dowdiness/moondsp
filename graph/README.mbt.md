# Compiled DSP graphs

`graph` accepts a `Patch[K]` blueprint built with `Patch::build` or
`Patch::build_stereo` and compiles it into a reusable `PatchRuntime[K]` runtime.
It analyzes and optimizes the graph once, compiles preallocated runtime state,
applies zero-allocation live controls, and supports optional block-boundary
crossfade replacement via `PatchRuntime::swap`.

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
  mixes independent patches; live editors use `Patch` and `PatchRuntime::swap`.
- **Downstream dependencies**: [`dsp/`](../dsp/) executes individual sample
  operations.

## API quick reference

| Category | Types | Key operations |
|---|---|---|
| **Authoring** | `Patch`, `PatchBuilder`, `Signal`, `StereoSignal`, `GateSignal`, `NodeKind` | `Patch::build`, `Patch::build_stereo`, `PatchBuilder::param/bind/gate/oscillator/sine/saw/square/triangle/adsr/decay/noise/constant/sample_player/feedback`, `Signal::lowpass/highpass/bandpass/gain/delay/pan/clip/max/min/warm/fold/crush/rate/shaped_by`, `StereoSignal::mixdown` |
| **Audio Runtime & Hot-Swap** | `PatchRuntime`, `Channels` | `PatchRuntime(patch, context, channels?)`, `channels`, `process`, `process_frames`, `output`, `swap`, `is_switching`, `reset`, `has_finished`, `rebind` |
| **Runtime Control** | `NodeParam`, `BindingMap`, `ParamHandle`, `GateHandle`, `ControlBatch`, `ControlStatus` | `Patch::control`, `Patch::gate_control`, `set`, `set_handle`, `set_gate`, `apply`, `check`, `restart`, `last_rejection` |
| **Diagnostics & Errors** | `PatchError`, `PatchCompileError`, `PatchSwapError`, `PatchRejection` | Structured rejection reporting using `Int32` authoring node indices; rejected audio-thread controls return a flat `ControlStatus` and `last_rejection()` names the offending key, node index, parameter, and value |

## Author, compile, process

The canonical pipeline is:

```text
Patch[K] (via Patch::build(...) or Patch::build_stereo(...))
  -> PatchRuntime(patch, context, channels?)
  -> PatchRuntime[K]
```

`Patch[K]` is the single immutable blueprint crossing between authoring and
runtime compilation; analyzed/optimized IR is maintained internally behind
`graph/internal/`. A patch without controls has type `Patch[Unit]` and compiles
directly with `PatchRuntime(patch, context)`. Build a `Patch[K]` once, then reuse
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
  let compiled = @graph.PatchRuntime(patch, context)

  compiled.process()

  assert_true(
    compiled.output().left.all(sample => (sample - 0.2).abs() < 0.000001),
  )
}
```

## Compilation failures

`Patch::build` (`PatchError`) validates bindings, cross-builder signal usage,
remap ranges, and sample-rate-independent parameter domains up front.
`PatchRuntime(...)` (`PatchCompileError`) rejects rate-dependent failures such as
an envelope stage longer than 2^31 − 1 samples or a delay line longer than
2^24 samples at the compile rate, or an explicit channel count mismatch.

```mbt check
///|
test "compile reports an attack too long at the sample rate" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    p.noise(seed=1U) * p.adsr(attack=1.0e5)
  })

  try @graph.PatchRuntime(patch, context) catch {
    InvalidParamValue(value~, ..) => assert_eq(value, 1.0e5)
    _ => assert_true(false)
  } noraise {
    _ => assert_true(false)
  }
}
```

## Runtime controls

Controls are addressed by key using `PatchBuilder::param`, `PatchBuilder::gate`,
`PatchBuilder::bind`, which returns a `BoundParam` accepted directly by node parameter slots.
Each bound key
has a typed handle: resolve it once with `Patch::control` or
`Patch::gate_control` (or the runtime's `control` / `gate_control`) and write
via `set_handle` or a preallocated `ControlBatch` with `apply`.

```mbt check
///|
test "retune a compiled graph" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.constant(1.0).gain(p.bind("level", default=0.25))
  })
  let compiled = @graph.PatchRuntime(patch, context)
  let level = patch.control("level").unwrap()
  let output = compiled.output().left

  compiled.process()
  assert_true(output.all(sample => sample == 0.25))

  assert_true(compiled.set_handle(level, 0.75) is Applied)
  compiled.process()
  assert_true(output.all(sample => sample == 0.75))

  let batch : @graph.ControlBatch[String] = @graph.ControlBatch(capacity=1)
  batch.set(level, 0.5)
  assert_true(compiled.apply(batch) is Applied)
  compiled.process()
  assert_true(output.all(sample => sample == 0.5))
}
```

## Channels

Mono patches are built with `Patch::build` (returning a `Signal`) and stereo
patches with `Patch::build_stereo` (returning a `StereoSignal`). The output's `left` and
`right` expose channel 0 and channel 1 as read-only `ArrayView[Float]` slices.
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
  let compiled = @graph.PatchRuntime(patch, context)
  assert_true(compiled.channels() is Stereo)

  compiled.process()

  assert_true(compiled.output().left.all(sample => sample > 0.99))
  assert_true(compiled.output().right.all(sample => sample.abs() < 0.000001))

  try @graph.PatchRuntime(patch, context, channels=Mono) catch {
    WrongChannels(expected=needed, actual=got, ..) =>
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
    let index = mod_osc.gain(p.bind("index", default=0.25))
    p.oscillator(p.constant(220.0), waveform=Sine, phase=index)
  })
  let compiled = @graph.PatchRuntime(patch, context)
  assert_true(compiled.set("index", 0.5) is Applied)
  compiled.process()

  // The same operators, ticked directly.
  let modulator = @dsp.Oscillator()
  let carrier = @dsp.Oscillator()
  let step = (hz : Double) => @dsp.PhaseStep::from_hz(hz, context.sample_rate)
  for i in 0..<64 {
    let offset = modulator.tick_sine(step=step(440.0)) * 0.5
    assert_eq(
      compiled.output().left[i],
      carrier.tick_sine_offset(step=step(220.0), phase_offset_turns=offset),
    )
  }
}
```

## Hot-swap

`PatchRuntime::swap` stages one compatible replacement for the next `process`
call. A positive `crossfade_samples` value uses an equal-power transition; the
default (`0`) replaces the graph immediately.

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
  let hot_swap = @graph.PatchRuntime(old_patch, context)

  assert_true(
    try hot_swap.swap(replacement) catch {
      _ => false
    } noraise {
      _ => true
    },
  )
  hot_swap.process()

  assert_true(hot_swap.output().left.all(sample => sample == 0.75))
}
```

## Real-time boundary

Compilation, analysis, and graph replacement may allocate. `process` on an
`PatchRuntime` operates on preallocated runtime state and renders
into the buffers it owns.

- [Technical reference](https://github.com/dowdiness/moondsp/blob/main/docs/technical-reference.md#351-compiled-graph--runtime-control-surface)
- [Graph boundary ADR](https://github.com/dowdiness/moondsp/blob/main/docs/decisions/0010-compiled-template-runtime-boundary.md)
- [External DSL lowering](https://github.com/dowdiness/moondsp/blob/main/docs/external-dsl-lowering.md)
