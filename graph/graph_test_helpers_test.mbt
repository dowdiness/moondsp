///|
/// Shared graph-test constants reduce repetition, but a wrong edit here can
/// affect multiple test expectations at once. Keep values local when they only
/// matter to a single case.
const STANDARD_SAMPLE_RATE : Double = 48000.0

///|
fn any_double(bits : UInt64) -> Double {
  match bits % 8UL {
    0UL => 1.0 / 0.0
    1UL => -1.0 / 0.0
    2UL => 0.0 / 0.0
    3UL => ((bits >> 3) % 200001UL).to_double() - 100000.0
    _ => bits.reinterpret_as_double()
  }
}

///|
/// `graph` with no control bindings.
fn unbound(graph : @graph.AnalyzedGraph) -> @graph.BoundTemplate[Unit] raise {
  @graph.BoundTemplate::of(graph, no_bindings())
}

///|
fn no_bindings() -> Array[@graph.ControlBinding[Unit]] {
  []
}

///|
/// A control of a test graph: a node's parameter or an envelope's gate.
#derive(Eq, Debug)
priv enum Ctl {
  Param(String, @graph.GraphParam)
  Gate(String)
}

///|
let every_graph_param : Array[@graph.GraphParam] = [
  Value,
  Frequency,
  Amount,
  Position,
  Threshold,
  Cutoff,
  Q,
  Feedback,
  DelayTime,
  Attack,
  Decay,
  Sustain,
  Release,
  Number,
  Pitch,
  Speed,
  Begin,
  End,
]

///|
/// A binding of every live parameter and envelope gate of `document` to its
/// `Ctl`.
fn ctl_bindings(
  document : @graph.GraphDocument,
) -> Array[@graph.ControlBinding[Ctl]] {
  let graph = @graph.AnalyzedGraph::analyze(document)
  let bindings = []
  for entry in document.entries() {
    for param in every_graph_param {
      if graph.param_target(entry.0, param) is Some(_) {
        bindings.push(
          @graph.ControlBinding::graph(
            key=Ctl::Param(entry.0, param),
            node=entry.0,
            param~,
          ),
        )
      }
    }
  }
  for name in graph.adsr_nodes() {
    bindings.push(@graph.ControlBinding::gate(key=Ctl::Gate(name), node=name))
  }
  bindings
}

///|
/// The graph of `document` with `ctl_bindings(document)`.
fn controlled(
  document : @graph.GraphDocument,
) -> @graph.BoundTemplate[Ctl] raise {
  @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(document),
    ctl_bindings(document),
  )
}

///|
/// `controls` staged for the slots `slot` resolves; aborts on a key it does
/// not resolve.
fn[K] staged(
  slot : (K) -> @graph.ControlSlot?,
  controls : Array[(K, Double)],
) -> @graph.ControlBatch[K] {
  let batch = @graph.ControlBatch(controls.length())
  for control in controls {
    batch.push(slot(control.0).unwrap(), control.1)
  }
  batch
}

///|
/// A graph owner, mono or terminal-stereo, behind one surface: `block` plays
/// one block and returns it, the left channel before the right.
priv struct GraphRig {
  block : () -> Array[Double]
  set : (Ctl, Double) -> @graph.GraphControlError?
  set_all : (Array[(Ctl, Double)]) -> @graph.GraphControlError?
  last_rejection : () -> @graph.GraphRejection[Ctl]?
}

///|
/// One block of `ctx`'s size from `play`, which fills a buffer per channel.
fn rig_block(
  ctx : DspContext,
  stereo : Bool,
) -> ((Array[AudioBuffer]) -> Unit) -> () -> Array[Double] {
  let size = ctx.block_size()
  let buffers = Array::makei(if stereo { 2 } else { 1 }, _ => {
    AudioBuffer::filled(size)
  })
  play => {
    () => {
      play(buffers)
      Array::makei(buffers.length() * size, i => buffers[i / size].get(i % size))
    }
  }
}

///|
/// A rig playing `dsp`.
fn mono_rig(dsp : @graph.Dsp[Ctl], ctx : DspContext) -> GraphRig {
  {
    block: rig_block(ctx, false)(buffers => dsp.process(ctx, buffers[0])),
    set: (key, value) => dsp.set(key, value),
    set_all: writes => dsp.set_all(staged(key => dsp.slot(key), writes)),
    last_rejection: () => dsp.last_rejection(),
  }
}

///|
/// A rig playing `dsp`.
fn stereo_rig(dsp : @graph.StereoDsp[Ctl], ctx : DspContext) -> GraphRig {
  {
    block: rig_block(ctx, true)(buffers => {
      dsp.process(ctx, buffers[0], buffers[1])
    }),
    set: (key, value) => dsp.set(key, value),
    set_all: writes => dsp.set_all(staged(key => dsp.slot(key), writes)),
    last_rejection: () => dsp.last_rejection(),
  }
}

///|
/// `document` compiled with `ctl_bindings(document)`.
fn graph_rig(
  document : @graph.GraphDocument,
  stereo : Bool,
  ctx : DspContext,
) -> GraphRig raise {
  let template = controlled(document)
  if stereo {
    stereo_rig(@graph.StereoDsp::compile(template, ctx), ctx)
  } else {
    mono_rig(@graph.Dsp::compile(template, ctx), ctx)
  }
}

///|
/// A topology controller playing `document` with `bindings`, and its
/// `queue_topology_edits`.
fn controller_rig(
  document : @graph.GraphDocument,
  bindings : Array[@graph.ControlBinding[Ctl]],
  stereo : Bool,
  crossfade : Int32,
  ctx : DspContext,
) -> (
  GraphRig,
  (Array[@graph.GraphTopologyEdit]) -> Result[
    Unit,
    @graph.GraphTopologyQueueError,
  ],
) raise {
  let block = rig_block(ctx, stereo)
  if stereo {
    let controller = @graph.StereoDspTopologyController::from_document(
      document,
      bindings,
      ctx,
      crossfade_samples=crossfade,
    )
    (
      {
        block: block(buffers => controller.process(ctx, buffers[0], buffers[1])),
        set: (key, value) => controller.set(key, value),
        set_all: writes => {
          controller.set_all(staged(key => controller.slot(key), writes))
        },
        last_rejection: () => controller.last_rejection(),
      },
      edits => controller.queue_topology_edits(edits),
    )
  } else {
    let controller = @graph.DspTopologyController::from_document(
      document,
      bindings,
      ctx,
      crossfade_samples=crossfade,
    )
    (
      {
        block: block(buffers => controller.process(ctx, buffers[0])),
        set: (key, value) => controller.set(key, value),
        set_all: writes => {
          controller.set_all(staged(key => controller.slot(key), writes))
        },
        last_rejection: () => controller.last_rejection(),
      },
      edits => controller.queue_topology_edits(edits),
    )
  }
}

///|
/// `count` blocks of `block`, one after another.
fn blocks_of(block : () -> Array[Double], count : Int32) -> Array[Double] {
  let samples = []
  for _ in 0..<count {
    samples.push_iter(block().iter())
  }
  samples
}

///|
const ADSR_TEST_SAMPLE_RATE : Double = 1000.0

///|
const SMALL_BLOCK_SIZE : Int32 = 4

///|
const LARGE_BLOCK_SIZE : Int32 = 8

///|
const OSCILLATOR_FREQ : Double = 440.0

///|
const NOISE_SEED : UInt32 = 123U

///|
const UNIT_SAMPLE : Double = 1.0

///|
const ZERO_SAMPLE : Double = 0.0

///|
const QUARTER_SAMPLE : Double = 0.25

///|
const HALF_GAIN : Double = 0.5

///|
const CLIP_THRESHOLD : Double = 0.2

///|
const LOWPASS_CUTOFF : Double = 1000.0

///|
const LOWPASS_Q : Double = 0.707

///|
const ADSR_ATTACK : Double = 0.001

///|
const ADSR_DECAY : Double = 0.001

///|
const ADSR_SUSTAIN_LEVEL : Double = 0.25

///|
const ADSR_RELEASE : Double = 0.002

///|
const DELAY_TIME : Double = 2.0 / STANDARD_SAMPLE_RATE

///|
const PAN_CENTER : Double = 0.0
