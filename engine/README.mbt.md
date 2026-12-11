# Host-independent patch engine

`engine` manages the lifecycle of compiled mono patches without browser globals,
JSON, or a host registry. It mounts `Patch[K]` blueprints, returns typed handles that
address controls by the slots of their patch, and mixes every playing patch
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

- **Upstream consumers**: `browser/` uses `PatchEngine` to fulfill browser
  mount requests; CLI tools and standalone MoonBit applications embed
  `PatchEngine` directly for headless audio rendering.
- **Downstream dependencies**: [`graph/`](../graph/) compiles DAG templates and
  provides `AudioPatch` runtimes; [`dsp/`](../dsp/) supplies `DspContext` and
  `AudioBuffer`. `engine` has zero dependencies on browser globals or JSON.

## API quick reference

| Category | Types | Key operations |
|---|---|---|
| **Lifecycle & Mixing** | `PatchEngine` | `PatchEngine::PatchEngine`, `PatchEngine::mount`, `PatchEngine::process`, `PatchEngine::close` |
| **Mounted Sound** | `MountedPatch` | `MountedPatch::play`, `MountedPatch::pause`, `MountedPatch::unmount`, `MountedPatch::set`, `MountedPatch::apply` |
| **Errors** | `PatchEngineError` | `InvalidConfiguration`, `EngineClosed`, `MountClosed`, `CapacityExceeded`, `InvalidHandle`, `InvalidPatch`, `BufferSizeMismatch` |

## Mount and play a patch

Construct an engine with a `DspContext` and the key type its mounts address
controls by. Mounting compiles a `Patch[K]` but leaves it paused.

Allocate the output buffer once and reuse it for each host callback. `process`
fills a buffer; it does not open an audio device or play through speakers.
The host owns output delivery. The examples use the `dsp`, `graph`, and `engine`
package aliases; the root `dowdiness/moondsp` facade also re-exports these types.
For a browser application, start with the
[browser package's API selector](../packages/browser/README.md#choose-an-api)
instead of implementing your own Worklet bridge.

```mbt check
///|
test "mount and play a graph" {
  let context = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let engine = @engine.PatchEngine::PatchEngine(context)
  let sound = engine.mount(
    @graph.Patch([
      ("osc", @graph.Node::oscillator(@dsp.Waveform::Sine, 375.0)),
      ("gain", @graph.Node::gain("osc", 0.1)),
      ("out", @graph.Node::output("gain")),
    ]),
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

`mount` compiles with `AudioPatch(patch, context, channels=Mono)`; attach
control bindings with `Patch::with_controls` (or inside `Patch::build`). Invalid
patches, including stereo ones (`WrongChannels`), raise
`PatchEngineError::InvalidPatch` with the underlying `PatchCompileError` and do not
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
  let engine = @engine.PatchEngine::PatchEngine(context)
  let quiet = engine.mount(
    @graph.Patch([
      ("constant", @graph.Node::constant(0.25)),
      ("out", @graph.Node::output("constant")),
    ]),
  )
  let loud = engine.mount(
    @graph.Patch([
      ("constant", @graph.Node::constant(0.5)),
      ("out", @graph.Node::output("constant")),
    ]),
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

`MountedPatch::apply` writes a staged `ControlUpdate` to the mounted patch;
its slots come from the mounted patch (`Patch::slot`). The patch
checks the whole update first and returns `ControlStatus::Applied` when it
succeeds; a rejected update returns the first failing write's `ControlStatus`
and changes nothing. The status allocates nothing; `MountedPatch::last_rejection`
names the key, target, and value off the audio thread. Lifecycle failures
raise `PatchEngineError`.

```mbt check
///|
test "set a mounted gain by key" {
  let context = @dsp.DspContext::DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let engine = @engine.PatchEngine::PatchEngine(context)
  let template = @graph.Patch([
    ("constant", @graph.Node::constant(1.0)),
    ("gain", @graph.Node::gain("constant", 0.5)),
    ("out", @graph.Node::output("gain")),
  ]).with_controls([@graph.Binding::param(key="level", node="gain", param=Gain)])
  let sound = engine.mount(template)
  let level = template.control("level").unwrap()
  let output = context.make_buffer()
  let batch : @graph.ControlUpdate[String] = @graph.ControlUpdate(capacity=2)

  ignore(batch.set(level, 0.25))
  assert_true(sound.apply(batch) is Applied)
  batch.clear()
  ignore(batch.set(level, 1.0))
  ignore(batch.set(level, 0.0 / 0.0))
  assert_true(sound.apply(batch) is @graph.ControlStatus::InvalidParamValue)
  assert_true(
    sound.last_rejection()
    is Some(
      @graph.PatchRejection::InvalidParamValue("level", _, _, _, entry=Some(1)),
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
  let engine = @engine.PatchEngine::PatchEngine(context, capacity=2)
  let sound = engine.mount(
    @graph.Patch([
      ("constant", @graph.Node::constant(0.25)),
      ("out", @graph.Node::output("constant")),
    ]),
  )
  sound.play()

  let rejected = try {
    let _ = engine.mount(
      @graph.Patch([
        ("constant", @graph.Node::constant(0.5)),
        ("out", @graph.Node::output("constant")),
      ]),
    )
    None
  } catch {
    error => Some(error)
  }
  assert_true(rejected is Some(@engine.PatchEngineError::MountClosed))

  sound.unmount()
  engine.close()
}
```

Separate `PatchEngine` instances have separate capacity, admission, playback,
and close state.

## Typed handles

`MountedPatch` is an opaque capability tied to its owning engine and slot
generation. If an unmounted slot is reused, the retired handle cannot play,
pause, or unmount the replacement.

Use the checked `PatchEngineError` variants at integration boundaries:

| Error | Meaning |
|---|---|
| `InvalidConfiguration` | Invalid context or engine capacity |
| `EngineClosed` | Operation after engine shutdown |
| `MountClosed` | Mount attempted after playback began |
| `CapacityExceeded` | No free mount slot |
| `InvalidHandle` | Retired or foreign mounted handle |
| `InvalidPatch(error)` | Graph compilation rejected |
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
  let engine : @engine.PatchEngine[String] = @engine.PatchEngine::PatchEngine(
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
    is Some(@engine.PatchEngineError::BufferSizeMismatch(expected=4, actual=3)),
  )
  assert_true(output.all(sample => sample == 0.25))
  engine.close()
}
```

Compilation and lifecycle mutation belong outside processing. Successful
`process` calls reuse preallocated graph and mix buffers. The caller must
serialize operations; `PatchEngine` is not a concurrent API.

## Package boundary

`engine` depends only on `dsp` and `graph`. It does not add scheduling,
parameter automation, hot-swap, or browser resource management.

- [`dsp/`](../dsp/) — buffers and signal-processing primitives.
- [`graph/`](../graph/) — compilation, controls, and hot-swap.
- [Browser API contract](../docs/browser-api-contract.md) — JavaScript adapter.
- [Technical reference](../docs/technical-reference.md#354-host-independent-patch-engine)
