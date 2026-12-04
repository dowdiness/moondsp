# Host-independent graph engine

`engine` manages the lifecycle of compiled mono graphs without browser globals,
JSON, or a host registry. It mounts bound templates, returns typed handles that
address controls by the slots of their template, and mixes every playing graph
into one caller-owned
`AudioBuffer`.

## Architecture context

In moondsp's layered design, `engine` sits alongside `voice` as an orchestrator
of compiled graphs, providing host-independent mounting and buffer mixing:

```text
[ Browser Worklet / Native CLI / Game Runtime ]
   ↓
[ engine ] ← (host-independent graph lifecycle, mounts, mixing)
   ↓
[ graph ] (topology validation & compilation)
   ↓
[ dsp ] (primitive state & buffer processing)
```

- **Upstream consumers**: `browser/` uses `GraphEngine` to fulfill browser
  mount requests; CLI tools and standalone MoonBit applications embed
  `GraphEngine` directly for headless audio rendering.
- **Downstream dependencies**: [`graph/`](../graph/) compiles DAG templates and
  provides `Dsp` runtimes; [`dsp/`](../dsp/) supplies `DspContext` and
  `AudioBuffer`. `engine` has zero dependencies on browser globals or JSON.

## API quick reference

| Category | Types | Key operations |
|---|---|---|
| **Lifecycle & Mixing** | `GraphEngine` | `GraphEngine::GraphEngine`, `GraphEngine::mount`, `GraphEngine::process`, `GraphEngine::close` |
| **Mounted Sound** | `MountedGraph` | `MountedGraph::play`, `MountedGraph::pause`, `MountedGraph::unmount`, `MountedGraph::set_all` |
| **Errors** | `GraphEngineError` | `InvalidConfiguration`, `EngineClosed`, `MountClosed`, `CapacityExceeded`, `InvalidHandle`, `InvalidGraph`, `BufferSizeMismatch` |

## Mount and play a graph

Construct an engine with a `DspContext` and the key type its mounts address
controls by. Mounting compiles a `BoundTemplate` but leaves it paused.

Allocate the output buffer once and reuse it for each host callback. `process`
fills a buffer; it does not open an audio device or play through speakers.
The host owns output delivery. The examples use the `dsp`, `graph`, and `engine`
package aliases; the root `dowdiness/moondsp` facade also re-exports these types.
For a browser application, start with the
[browser package's API selector](../packages/browser/README.md#choose-an-api)
instead of implementing your own Worklet bridge.

```mbt check
///|
/// `document` with no control bindings.
fn unbound(
  document : @graph.GraphDocument,
) -> @graph.BoundTemplate[String] raise {
  @graph.BoundTemplate::of(@graph.AnalyzedGraph::analyze(document), [])
}

///|
test "mount and play a graph" {
  let context = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let engine = @engine.GraphEngine::GraphEngine(context)
  let sound = engine.mount(
    unbound(
      @graph.GraphDocument::of([
        ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Sine, 375.0)),
        ("gain", @graph.DspNode::gain("osc", 0.1)),
        ("out", @graph.DspNode::output("gain")),
      ]),
    ),
  )
  let output = context.make_buffer()

  engine.process(output)
  assert_true(output.all(sample => sample == 0.0))

  sound.play()
  engine.process(output)
  assert_true(output.any(sample => sample != 0.0))

  sound.unmount()
  engine.close()
}
```

`mount` compiles with `Dsp::compile(template, context, channels=Mono)`; bind
the template with `BoundTemplate::of` after `AnalyzedGraph::analyze`. Invalid
graphs, including stereo ones (`WrongChannels`), raise
`GraphEngineError::InvalidGraph` with the underlying compile error and do not
consume capacity.

## Mix independent mounts

Each mount owns independent DSP state. `process` clears the destination and
writes the mono sum of all playing mounts.

```mbt check
///|
test "mix playing mounts" {
  let context = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let engine = @engine.GraphEngine::GraphEngine(context)
  let quiet = engine.mount(
    unbound(
      @graph.GraphDocument::of([
        ("constant", @graph.DspNode::constant(0.25)),
        ("out", @graph.DspNode::output("constant")),
      ]),
    ),
  )
  let loud = engine.mount(
    unbound(
      @graph.GraphDocument::of([
        ("constant", @graph.DspNode::constant(0.5)),
        ("out", @graph.DspNode::output("constant")),
      ]),
    ),
  )
  let output = context.make_buffer()

  quiet.play()
  loud.play()
  engine.process(output)
  assert_true(output.all(sample => sample == 0.75))

  quiet.pause()
  engine.process(output)
  assert_true(output.all(sample => sample == 0.5))

  loud.unmount()
  quiet.unmount()
  engine.close()
}
```

`pause` preserves a graph's DSP state; resuming continues from the same phase.
`unmount` permanently detaches the graph and is idempotent.

## Set controls by slot

`MountedGraph::set_all` writes a staged `ControlBatch` to the mounted graph;
its slots come from the mounted template (`BoundTemplate::slot`). The graph
checks the whole batch first and returns `None` when it applied; a rejected
batch returns `Some` of the first failing write's `GraphControlError` and
changes nothing. The code allocates nothing; `MountedGraph::last_rejection`
names the key, target and value off the audio thread. Lifecycle failures
raise.

```mbt check
///|
test "set a mounted gain by key" {
  let context = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let engine = @engine.GraphEngine::GraphEngine(context)
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(1.0)),
    ("gain", @graph.DspNode::gain("constant", 0.5)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let template = @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(document),
    [@graph.ControlBinding::graph(key="level", node="gain", param=Amount)],
  )
  let sound = engine.mount(template)
  let level = template.slot("level").unwrap()
  let output = context.make_buffer()
  let batch : @graph.ControlBatch[String] = @graph.ControlBatch(2)

  batch.push(level, 0.25)
  assert_true(sound.set_all(batch) is None)
  batch.clear()
  batch.push(level, 1.0)
  batch.push(level, 0.0 / 0.0)
  assert_true(
    sound.set_all(batch) is Some(@graph.GraphControlError::InvalidParamValue),
  )
  assert_true(
    sound.last_rejection()
    is Some(
      @graph.GraphRejection::InvalidParamValue("level", _, _, _, entry=Some(1)),
    ),
  )
  sound.play()
  engine.process(output)
  assert_true(output.all(sample => sample == 0.25))
  engine.close()
}
```

## Capacity and admission

An engine has a fixed mount capacity, defaulting to 16. Capacity must be
positive. A failed mount leaves the engine usable.

Calling `play` seals further mount admission for that engine. Mount every graph
needed for the session before playback begins. Pausing or unmounting after
playback does not reopen admission.

```mbt check
///|
test "play seals mount admission" {
  let context = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let engine = @engine.GraphEngine::GraphEngine(context, capacity=2)
  let sound = engine.mount(
    unbound(
      @graph.GraphDocument::of([
        ("constant", @graph.DspNode::constant(0.25)),
        ("out", @graph.DspNode::output("constant")),
      ]),
    ),
  )
  sound.play()

  let rejected = try {
    let _ = engine.mount(
      unbound(
        @graph.GraphDocument::of([
          ("constant", @graph.DspNode::constant(0.5)),
          ("out", @graph.DspNode::output("constant")),
        ]),
      ),
    )
    None
  } catch {
    error => Some(error)
  }
  assert_true(rejected is Some(@engine.GraphEngineError::MountClosed))

  sound.unmount()
  engine.close()
}
```

Separate `GraphEngine` instances have separate capacity, admission, playback,
and close state.

## Typed handles

`MountedGraph` is an opaque capability tied to its owning engine and slot
generation. If an unmounted slot is reused, the retired handle cannot play,
pause, or unmount the replacement.

Use the checked `GraphEngineError` variants at integration boundaries:

| Error | Meaning |
|---|---|
| `InvalidConfiguration` | Invalid context or engine capacity |
| `EngineClosed` | Operation after engine shutdown |
| `MountClosed` | Mount attempted after playback began |
| `CapacityExceeded` | No free mount slot |
| `InvalidHandle` | Retired or foreign mounted handle |
| `InvalidGraph(error)` | Graph compilation rejected |
| `BufferSizeMismatch` | Output length differs from the context block size |

`close` is idempotent. It releases mounted graphs and invalidates handles that
were still attached.

## Processing contract

The output buffer length must exactly match the engine's block size. A mismatch
is rejected before the buffer changes or any graph advances.

```mbt check
///|
test "reject a mismatched output buffer" {
  let context = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let engine : @engine.GraphEngine[String] = @engine.GraphEngine::GraphEngine(
    context,
  )
  let output = @dsp.AudioBuffer::filled(3, init=0.25)
  let rejected = try {
    engine.process(output)
    None
  } catch {
    error => Some(error)
  }

  assert_true(
    rejected
    is Some(@engine.GraphEngineError::BufferSizeMismatch(expected=4, actual=3)),
  )
  assert_true(output.all(sample => sample == 0.25))
  engine.close()
}
```

Compilation and lifecycle mutation belong outside processing. Successful
`process` calls reuse preallocated graph and mix buffers. The caller must
serialize operations; `GraphEngine` is not a concurrent API.

## Package boundary

`engine` depends only on `dsp` and `graph`. It does not add scheduling,
parameter automation, hot-swap, or browser resource management.

- [`dsp/`](../dsp/) — buffers and signal-processing primitives.
- [`graph/`](../graph/) — compilation, controls, and hot-swap.
- [Browser API contract](../docs/browser-api-contract.md) — JavaScript adapter.
- [Technical reference](../docs/technical-reference.md#354-host-independent-graph-engine)
