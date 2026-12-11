# Compiled DSP graphs

`graph` accepts a `Patch[K]` blueprint and compiles it into a reusable `AudioPatch[K]`
runtime. It validates topology, optimizes the graph once, compiles preallocated
runtime state, applies live controls, and supports block-boundary replacement
and live topology editing via `LivePatch[K]`.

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
[ graph ] ← (topology validation, optimization, compilation, hot-swap)
   ↓
[ dsp ] (primitive state & buffer processing)
```

- **Upstream consumers**: [`voice/`](../voice/) compiles templates into voice
  slots and applies pitch/gate controls; [`engine/`](../engine/) mounts and
  mixes independent patches; live editors use `Patch` and `LivePatch`.
- **Downstream dependencies**: [`dsp/`](../dsp/) executes individual sample
  operations; [`identity/`](../identity/) provides stable node IDs and
  revisions across edits.

## API quick reference

| Category | Types | Key operations |
|---|---|---|
| **Authoring** | `Patch`, `PatchBuilder`, `Signal`, `GateSignal`, `SignalRate`, `Node`, `NodeKind` | `Patch::build`, `Patch(entries)`, `Patch::with_controls`, `Patch::edit`, `Patch::node_rate`, `PatchBuilder::param/gate/oscillator/sine/saw/square/triangle/adsr/noise/constant/value`, `Signal::lowpass/highpass/bandpass/gain/delay/pan/clip/apply_envelope/bind/named` |
| **Audio Runtime** | `AudioPatch`, `Channels` | `AudioPatch(patch, context, channels?)`, `channels`, `process`, `left`, `right`, `reset`, `has_finished`, `rebind` |
| **Runtime Control** | `Binding`, `NodeParam`, `BindingMap`, `ParamHandle`, `GateHandle`, `ControlUpdate`, `ControlStatus`, `ValueRef` | `Binding::param`, `Binding::gate`, `Binding::value`, `Patch::control`, `Patch::value`, `set`, `set_handle`, `apply`, `check`, `restart`, `value`, `last_rejection` |
| **Live Editing & Hot-Swap** | `LivePatch`, `PatchEdit` | `LivePatch(patch, context, crossfade_samples?, channels?)`, `swap`, `edit`, `edit_one`, `process`, `set`, `set_handle`, `apply` |
| **Diagnostics & Errors** | `PatchError`, `PatchEditError`, `PatchCompileError`, `LivePatchError`, `LivePatchEditError`, `PatchRejection` | Structured rejection reporting for invalid nodes, edits, bindings, cycles, or channel mismatches; rejected audio-thread controls return a flat `ControlStatus` and `last_rejection()` names the offending key, target, and value |

## Author, compile, process

The canonical pipeline is:

```text
Patch[K] (via Patch(entries) or Patch::build(...), optionally .with_controls(...))
  -> AudioPatch(patch, context, channels?)
  -> AudioPatch[K]
```
`Patch[K]` is the single immutable blueprint crossing between authoring and
runtime compilation; analyzed/optimized IR (`AnalyzedGraph`) is maintained
internally behind `graph/internal/`. A patch without controls has type
`Patch[Unit]` and compiles directly with `AudioPatch(patch, context)`. Build and
bind a `Patch[K]` once, then reuse it when creating multiple runtime instances
such as the slots in a `VoicePool`.

Internal analysis normalizes node order regardless of declaration or edit
sequence. Compilation builds a checked internal program before allocating
runtime state; each `AudioPatch` instance owns its mutable parameters and
histories.

```mbt check
///|
test "compile and process a mono graph" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let document = @graph.Patch([
    ("src", @graph.Node::constant(0.5)),
    ("amp", @graph.Node::gain("src", 0.4)),
    ("out", @graph.Node::output("amp")),
  ])
  let template = document.with_controls(([] : Array[@graph.Binding[Unit]]))
  let compiled = @graph.AudioPatch(template, context)

  compiled.process()

  assert_true(compiled.left().all(sample => (sample - 0.2).abs() < 0.000001))
}
```

Inputs refer to node names. In the example, `amp` reads `src`, and the terminal
output reads `amp`. Entries may appear out of dependency order; the compiler
topologically sorts reachable nodes.

## Compilation failures

`Patch(...)`, `Patch::with_controls`, and `AudioPatch(...)` raise typed errors
explaining why an input was rejected. Compilation (`PatchCompileError`)
rejects missing or multiple outputs, a filter cutoff at or above the Nyquist
frequency of the compile rate, a delay line longer than 2^24 samples at the
compile rate, unreachable nodes, and unsupported feedback
cycles. Authoring (`PatchError`) validates node names, input references, control
bindings, and every sample-rate-independent parameter domain up front.

```mbt check
///|
test "compile reports a cutoff above Nyquist" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let document = @graph.Patch([
    ("src", @graph.Node::noise(1)),
    (
      "lpf",
      @graph.Node::biquad(input="src", mode=LowPass, cutoff_hz=30000.0, q=0.707),
    ),
    ("out", @graph.Node::output("lpf")),
  ])
  let template = document.with_controls(([] : Array[@graph.Binding[Unit]]))

  try @graph.AudioPatch(template, context) catch {
    InvalidParamValue(name, _, _, value) => {
      assert_eq(name, "lpf")
      assert_eq(value, 30000.0)
    }
    _ => assert_true(false)
  } noraise {
    _ => assert_true(false)
  }
}
```

## Runtime controls

Controls are addressed by key. `Patch::with_controls` (or `PatchBuilder::param` /
`PatchBuilder::gate` / `Signal::bind` inside `Patch::build`) validates each `Binding` against the
patch: a parameter binding names a node and `NodeParam` and converts the key's
value through `unit` times `scale`; a gate binding names an `Adsr` node and
opens it at 1 and closes it at 0; a value binding names a value the patch's
owner keeps beside the patch. Each bound key has a slot: resolve it once with
`Patch::control` (or the owner's `control`) and `set_handle(handle, value)` sets every
target of the key. `set(key, value)` resolves and writes. A `ControlUpdate`,
made with a fixed capacity, stages slot writes that `apply` checks whole before
applying them in order, returning a flat `ControlStatus`.

`AudioPatch` has this one control surface. `restart(update)` starts the patch
afresh from a `ControlUpdate`; a voice starts each note with it. `value` reads
a bound value by the `ValueRef` that `Patch::value` resolves, and `rebind`
views a running patch through another patch's slots.
`graph_restart_property_test.mbt` states the rules of restarts and values.

```mbt check
///|
test "retune a compiled graph" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let document = @graph.Patch([
    ("src", @graph.Node::constant(1.0)),
    ("amp", @graph.Node::gain("src", 0.25)),
    ("out", @graph.Node::output("amp")),
  ])
  let template = document.with_controls([
    @graph.Binding::param(key="level", node="amp", param=Gain),
  ])
  let compiled = @graph.AudioPatch(template, context)
  let level = template.control("level").unwrap()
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

The settable parameters depend on the node kind. See the technical reference
for the current parameter matrix and validation rules.

## Channels

A compiled graph owns its output: `process` renders one block into it, and
`left()` and `right()` give channel 0 and channel 1 as read-only
`ArrayView[Float]` slices, the same buffer for a
mono output. `channels()` is `Mono` or `Stereo`, inferred at compile. Read the
buffers after each `process`; the next one overwrites them, so do not keep
their samples across blocks. An owner that needs a channel count states it
with `channels=`, and compile then rejects a graph whose output has another
one with `WrongChannels`.

```mbt check
///|
test "compile a stereo graph" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let template = @graph.Patch([
    ("src", @graph.Node::constant(1.0)),
    ("pan", @graph.Node::pan("src", -1.0)),
    ("out", @graph.Node::output("pan")),
  ]).with_controls(([] : Array[@graph.Binding[Unit]]))
  let compiled = @graph.AudioPatch(template, context)
  assert_true(compiled.channels() is Stereo)

  compiled.process()

  assert_true(compiled.left().all(sample => sample > 0.99))
  assert_true(compiled.right().all(sample => sample.abs() < 0.000001))

  try @graph.AudioPatch(template, context, channels=Mono) catch {
    WrongChannels(name, needed, got) => {
      assert_eq(name, "out")
      assert_true(needed is Mono && got is Stereo)
    }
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
  let document = @graph.Patch([
    ("mod_hz", @graph.Node::constant(440.0)),
    ("mod", @graph.Node::oscillator_from("mod_hz", Sine)),
    ("index", @graph.Node::gain("mod", 0.25)),
    ("car_hz", @graph.Node::constant(220.0)),
    ("car", @graph.Node::oscillator_from("car_hz", Sine, phase="index")),
    ("out", @graph.Node::output("car")),
  ])
  let template = document.with_controls([
    @graph.Binding::param(key="index", node="index", param=Gain),
  ])
  let compiled = @graph.AudioPatch(template, context)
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

`LivePatch` stages one compatible
replacement for the next `process` call. A positive `crossfade_samples` value
uses an equal-power transition; the default replaces the graph immediately.

```mbt check
///|
test "replace a graph at a block boundary" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let old_patch = @graph.Patch([
    ("src", @graph.Node::constant(0.25)),
    ("out", @graph.Node::output("src")),
  ])
  let replacement = @graph.Patch([
    ("src", @graph.Node::constant(0.75)),
    ("out", @graph.Node::output("src")),
  ])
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

Replacement patches must match the active patch's channel count; `swap`
compiles the replacement at the live patch's context, reports the first error
(`LivePatchError`), and changes nothing on failure. Prepare replacements on the
control side, not in the audio callback. Controls on a `LivePatch` address the
active and any pending patch by the slots of the patch it was made from. A
`LivePatch`'s `left()` and `right()` are its own buffers, the same ones before,
during, and after a swap.

Internally `LivePatch` is either playing one patch or crossfading between two.
Staging prepares the completion state; the render callback only advances fade
progress and adopts that prebuilt state. Calling `swap` again replaces the
pending patch and restarts the fade; `edit` / `edit_one` reject another edit
with `LivePatchEditError::PendingSwap` until the active swap is adopted.

## Topology editing and stable identity

`LivePatch` applies transactional, name-based `PatchEdit` batches (`edit` /
`edit_one`), recompiles a replacement, and stages it for block-boundary
adoption. It holds its control bindings and validates them again against each
edited patch; a batch that breaks bindings or topology is rejected with
`LivePatchEditError::InvalidPatch`. Each edit recompiles with the live patch's
channel count, so an edit that changes the output's count raises
`LivePatchEditError::RecompileRejected`. `Patch` owns the ordered node entries and
revisions used by editors.

Edits identify nodes and input references by name. New node names must be fresh;
deleted names remain retired and cannot be reused. Compatible DSP histories
follow surviving nodes by name and kind.

Use these layers for structural live editing:

1. create a `Patch[K]` with its control bindings on the control side;
2. derive `PatchEdit` values using node names, and controls by key;
3. stage the validated replacement via `LivePatch::edit` or `LivePatch::swap`;
4. let the next `process` block adopt it.

## Real-time boundary

Compilation, analysis, topology editing, and graph replacement may allocate.
`process` on a graph, hot swap or topology controller operates on
preallocated runtime state and renders into the buffers it owns. A block of
the context's block size is rendered, then zeros up to the compiled capacity;
a block larger than the compiled capacity renders silence.

The graph package owns topology and runtime control. DSP algorithms remain in
[`dsp/`](../dsp/); polyphonic allocation and mixing remain in
[`voice/`](../voice/).

- [Technical reference](../docs/technical-reference.md#351-compiled-graph--runtime-control-surface)
- [Graph boundary ADR](../docs/decisions/0010-compiled-template-runtime-boundary.md)
- [External DSL lowering](../docs/external-dsl-lowering.md)
