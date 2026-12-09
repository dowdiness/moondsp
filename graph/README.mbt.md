# Compiled DSP graphs

`graph` accepts a named `GraphDocument` and compiles it into a reusable DSP
runtime. It validates topology, optimizes the graph once, compiles preallocated
runtime state, applies live controls, and supports block-boundary replacement.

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
  mixes independent graphs; live editors use `GraphDocument` and hot-swap.
- **Downstream dependencies**: [`dsp/`](../dsp/) executes individual sample
  operations; [`identity/`](../identity/) provides stable node IDs and
  revisions across edits.

## API quick reference

| Category | Types | Key operations |
|---|---|---|
| **Authoring** | `DspNode`, `DspNodeKind`, `GraphDocument`, `GraphBuilder` | `GraphDocument::of`, `GraphDocument::edit`, `DspNode::constant`, `DspNode::oscillator`, `DspNode::oscillator_from`, `DspNode::gain`, `DspNode::biquad`, `DspNode::adsr`, `DspNode::delay`, `DspNode::pan`, `DspNode::output`, `GraphBuilder::analyze`, `GraphBuilder::document` |
| **Compilation** | `AnalyzedGraph`, `BoundTemplate`, `Dsp`, `Channels` | `AnalyzedGraph::analyze`, `BoundTemplate::of`, `Dsp::compile`, `Dsp::channels`, `Dsp::process`, `Dsp::left`, `Dsp::right` |
| **Runtime Control** | `ControlBinding`, `GraphParam`, `BoundTemplate`, `ControlBindingMap`, `ControlSlot`, `ControlBatch`, `CellRef` | `ControlBinding::graph`, `ControlBinding::gate`, `ControlBinding::cell`, `BoundTemplate::slot`, `BoundTemplate::cell`, `Dsp::write`, `Dsp::set`, `ControlBatch::push`, `Dsp::set_all`, `Dsp::check_all`, `Dsp::restart`, `Dsp::cell`, `Dsp::addressed_by`, `Dsp::last_rejection` |
| **Hot-Swap & Topology** | `DspHotSwap`, `DspTopologyController`, `GraphDocument` | `DspHotSwap::from_graph`, `DspHotSwap::queue_swap`, `DspTopologyController::from_document`, `DspTopologyController::queue_topology_edit`, `DspTopologyController::queue_topology_edits`, `GraphDocument::edit` |
| **Diagnostics & Errors** | `GraphCompileError`, `ControlBindingError`, `GraphControlError`, `GraphRejection`, `GraphTopologyQueueError`, `GraphTopologyEditError` | Structured rejection reporting for cycles, invalid params, invalid bindings, input mismatches, or hot-swap capacity and channel differences; a rejected control returns a field-less code and `last_rejection` names its key, target and value |

## Analyze, compile, process

The canonical boundary is:

```text
GraphDocument
  -> AnalyzedGraph::analyze
  -> AnalyzedGraph
  -> BoundTemplate::of (control bindings)
  -> BoundTemplate
  -> Dsp::compile
  -> Dsp
```
`AnalyzedGraph` is the only exchange type between graph authoring and runtime
compilation. A `BoundTemplate` pairs it with the control bindings validated
against it; a graph without controls is compiled from
`BoundTemplate::of(graph, [])`. Bind once and reuse the template when creating
multiple runtime instances, such as the slots in a voice pool.

Analysis consumes a named authoring document, including drafts that cannot
execute, and positions its nodes the same way whatever order they were
declared or edited in. Compilation builds a checked internal program before
allocating runtime state. The program retains feedback routing and compile
context; each runtime instance owns its mutable parameters and histories.

```mbt check
///|
test "compile and process a mono graph" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(0.5)),
    ("amp", @graph.DspNode::gain("src", 0.4)),
    ("out", @graph.DspNode::output("amp")),
  ])
  let template = @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(document),
    ([] : Array[@graph.ControlBinding[Unit]]),
  )
  let compiled = @graph.Dsp::compile(template, context)

  compiled.process(context)

  assert_true(compiled.left().all(sample => (sample - 0.2).abs() < 0.000001))
}
```

Inputs refer to node names. In the example, `amp` reads `src`, and the terminal
output reads `amp`. Entries may appear out of dependency order; the compiler
topologically sorts reachable nodes.

## Compilation failures

`BoundTemplate::of` and `Dsp::compile` raise the reason
they reject their input. Compilation
rejects missing or multiple outputs, a filter cutoff at or above the Nyquist
frequency of the compile rate, a delay line longer than 2^24 samples at the
compile rate, unreachable nodes, and unsupported feedback
cycles. `GraphDocument::of` validates node names, input references, and every
other parameter domain during authoring (`GraphDocumentError::InvalidParamValue`).

```mbt check
///|
test "compile reports a cutoff above Nyquist" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::noise(1)),
    (
      "lpf",
      @graph.DspNode::biquad(
        input="src",
        mode=LowPass,
        cutoff_hz=30000.0,
        q=0.707,
      ),
    ),
    ("out", @graph.DspNode::output("lpf")),
  ])
  let template = @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(document),
    ([] : Array[@graph.ControlBinding[Unit]]),
  )

  try @graph.Dsp::compile(template, context) catch {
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

Controls are addressed by key. `BoundTemplate::of` validates each
`ControlBinding` against the analyzed graph: a graph binding names a node and
parameter and converts the key's value through `unit` times `scale`; a gate
binding names an `Adsr` node and opens it at 1 and closes it at 0; a cell
binding names a value the graph's owner keeps beside the graph. Each bound
key has a slot: resolve it once with `BoundTemplate::slot` (or the owner's
`slot`) and `write(slot, value)` sets every target of the key. `set(key,
value)` resolves and writes. A `ControlBatch`, made with a fixed capacity,
stages slot writes that `set_all` checks whole before applying them in
order.

`Dsp` has this one control surface. `restart(batch)` starts the graph afresh
from a batch; a voice starts each note with it. `cell` reads a cell by the
`CellRef` that `BoundTemplate::cell` resolves, and `addressed_by` views a
running graph through another template's slots.
`graph_restart_property_test.mbt` states the rules of restarts and cells.

```mbt check
///|
test "retune a compiled graph" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(1.0)),
    ("amp", @graph.DspNode::gain("src", 0.25)),
    ("out", @graph.DspNode::output("amp")),
  ])
  let template = @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(document),
    [@graph.ControlBinding::graph(key="level", node="amp", param=Amount)],
  )
  let compiled = @graph.Dsp::compile(template, context)
  let level = template.slot("level").unwrap()
  let output = compiled.left()

  compiled.process(context)
  assert_true(output.all(sample => sample == 0.25))

  assert_true(compiled.write(level, 0.75) is None)
  compiled.process(context)
  assert_true(output.all(sample => sample == 0.75))

  let batch : @graph.ControlBatch[String] = @graph.ControlBatch(1)
  batch.push(level, 0.5)
  assert_true(compiled.set_all(batch) is None)
  compiled.process(context)
  assert_true(output.all(sample => sample == 0.5))
}
```

The settable parameters depend on the node kind. See the technical reference
for the current parameter matrix and validation rules.

## Channels

A compiled graph owns its output: `process` renders one block into it, and
`left()` and `right()` give channel 0 and channel 1 as read-only
`BufferView`s, the same buffer for a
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
  let template = @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(
      @graph.GraphDocument::of([
        ("src", @graph.DspNode::constant(1.0)),
        ("pan", @graph.DspNode::pan("src", -1.0)),
        ("out", @graph.DspNode::output("pan")),
      ]),
    ),
    ([] : Array[@graph.ControlBinding[Unit]]),
  )
  let compiled = @graph.Dsp::compile(template, context)
  assert_true(compiled.channels() is Stereo)

  compiled.process(context)

  assert_true(compiled.left().all(sample => sample > 0.99))
  assert_true(compiled.right().all(sample => sample.abs() < 0.000001))

  try @graph.Dsp::compile(template, context, channels=Mono) catch {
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
  let document = @graph.GraphDocument::of([
    ("mod_hz", @graph.DspNode::constant(440.0)),
    ("mod", @graph.DspNode::oscillator_from("mod_hz", Sine)),
    ("index", @graph.DspNode::gain("mod", 0.25)),
    ("car_hz", @graph.DspNode::constant(220.0)),
    ("car", @graph.DspNode::oscillator_from("car_hz", Sine, phase="index")),
    ("out", @graph.DspNode::output("car")),
  ])
  let template = @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(document),
    [@graph.ControlBinding::graph(key="index", node="index", param=Amount)],
  )
  let compiled = @graph.Dsp::compile(template, context)
  assert_true(compiled.set("index", 0.5) is None)
  compiled.process(context)

  // The same operators, ticked directly.
  let modulator = @dsp.Oscillator()
  let carrier = @dsp.Oscillator()
  let step = (hz : Double) => @dsp.PhaseStep(hz, context.sample_rate())
  for i in 0..<64 {
    let offset = Float::from_double(modulator.tick(step=step(440.0))) * 0.5
    assert_eq(
      compiled.left().get(i),
      Float::from_double(
        carrier.tick(step=step(220.0), phase_offset_turns=offset.to_double()),
      ),
    )
  }
}
```

## Hot-swap

`DspHotSwap` stages one compatible
replacement for the next `process` call. A positive `crossfade_samples` value
uses an equal-power transition; the default replaces the graph immediately.

```mbt check
///|
test "replace a graph at a block boundary" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let unbound = (document : @graph.GraphDocument) => {
    @graph.BoundTemplate::of(
      @graph.AnalyzedGraph::analyze(document),
      ([] : Array[@graph.ControlBinding[Unit]]),
    )
  }
  let old_graph = @graph.Dsp::compile(
    unbound(
      @graph.GraphDocument::of([
        ("src", @graph.DspNode::constant(0.25)),
        ("out", @graph.DspNode::output("src")),
      ]),
    ),
    context,
  )
  let replacement = @graph.Dsp::compile(
    unbound(
      @graph.GraphDocument::of([
        ("src", @graph.DspNode::constant(0.75)),
        ("out", @graph.DspNode::output("src")),
      ]),
    ),
    context,
  )
  let hot_swap = @graph.DspHotSwap::from_graph(old_graph)

  assert_true((try hot_swap.queue_swap(replacement) catch { _ => false } noraise { _ => true }))
  hot_swap.process(context)

  assert_true(hot_swap.left().all(sample => sample == 0.75))
}
```

Replacement graphs must match the active graph's sample rate, block capacity
and channel count; `queue_swap` reports the first mismatch and changes
nothing. Compile and queue replacements on the control side, not in the audio
callback. Controls on a hot swap address the active and any pending graph by
the slots of the graph it was made from. A hot swap's `left()` and `right()`
are its own buffers, the same ones before, during and after a swap.

Internally a wrapper is either playing one graph or switching between two.
Queueing prepares the completion state; the render callback only advances fade
progress and adopts that prebuilt state. Direct requeue replaces the next graph
and restarts the fade; topology controllers reject another edit until adoption.

## Topology editing and stable identity

`DspTopologyController` applies transactional, name-based `GraphTopologyEdit`
batches, recompiles a replacement, and stages it through an internal hot-swap.
It holds its control bindings and validates them again against each edited
document; a batch they no longer fit is rejected with
`GraphTopologyQueueError::InvalidBindings`. Each edit recompiles with the
controller's channel count, so an edit that changes the output's count is
`RecompileRejected`. `GraphDocument` owns the ordered node entries and
revisions used by editors.

Edits identify nodes and input references by name. New node ids must be fresh;
deleted ids remain retired and cannot be reused. Compatible DSP histories
follow surviving nodes by name and kind.

Use these layers for structural live editing:

1. create a `GraphDocument` and its control bindings on the control side;
2. derive topology edits using node names, and controls by key;
3. queue the validated replacement;
4. let the next process block adopt it.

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
