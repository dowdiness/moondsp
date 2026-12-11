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
fn unbound(graph : @graph.Patch[Unit]) -> @graph.Patch[Unit] raise {
  graph.with_controls(no_bindings())
}

///|
fn no_bindings() -> Array[@graph.Binding[Unit]] {
  []
}

///|
/// A control of a test graph: a node's parameter or an envelope's gate.
#derive(Eq, Debug)
priv enum Ctl {
  Param(String, @graph.NodeParam)
  Gate(String)
}

///|
let every_graph_param : Array[@graph.NodeParam] = [
  Value,
  Frequency,
  Gain,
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
  Sample,
  Pitch,
  Speed,
  Begin,
  End,
]

///|
/// The target `BoundTemplate::of` resolves for parameter `param` of the node
/// named `node`, or `None` when it refuses the binding.
fn resolved_param(
  graph : @graph.Patch[Unit],
  node : String,
  param : @graph.NodeParam,
) -> @graph.ParamTarget? {
  let template = graph.with_controls([
    @graph.Binding::param(key=(), node~, param~),
  ]) catch {
    _ => return None
  }
  guard template.bindings().in_order()[0].1 is Param(target, ..) else {
    return None
  }
  Some(target)
}

///|
/// A binding of every live parameter and envelope gate of `document` to its
/// `Ctl`.
fn ctl_bindings(document : @graph.Patch[Unit]) -> Array[@graph.Binding[Ctl]] {
  let graph = document
  let bindings = []
  for entry in document.entries() {
    for param in every_graph_param {
      if resolved_param(graph, entry.0, param) is Some(_) {
        bindings.push(
          @graph.Binding::param(
            key=Ctl::Param(entry.0, param),
            node=entry.0,
            param~,
          ),
        )
      }
    }
  }
  for name in graph.adsr_nodes() {
    bindings.push(@graph.Binding::gate(key=Ctl::Gate(name), node=name))
  }
  bindings
}

///|
/// The graph of `document` with `ctl_bindings(document)`.
fn controlled(document : @graph.Patch[Unit]) -> @graph.Patch[Ctl] raise {
  document.with_controls(ctl_bindings(document))
}

///|
/// `controls` staged for the slots `slot` resolves; aborts on a key it does
/// not resolve.
fn[K] staged(
  slot : (K) -> @graph.ParamHandle[K]?,
  gate_slot : (K) -> @graph.GateHandle[K]?,
  controls : Array[(K, Double)],
) -> @graph.ControlUpdate[K] {
  let batch = @graph.ControlUpdate(capacity=controls.length()) catch {
    NegativeCapacity(_) => abort("a length is not negative")
  }
  for control in controls {
    match slot(control.0) {
      Some(handle) => ignore(batch.set(handle, control.1))
      None =>
        ignore(batch.set_gate(gate_slot(control.0).unwrap(), control.1 == 1.0))
    }
  }
  batch
}

///|
/// A graph owner behind one surface: `block` plays one block and returns
/// it, the left channel before the right.
priv struct GraphRig {
  block : () -> Array[Double]
  set : (Ctl, Double) -> @graph.ControlStatus
  set_all : (Array[(Ctl, Double)]) -> @graph.ControlStatus
  last_rejection : () -> @graph.PatchRejection[Ctl]?
}

///|
fn rig_channels(stereo : Bool) -> @graph.Channels {
  if stereo {
    Stereo
  } else {
    Mono
  }
}

///|
/// One block of `ctx`'s size from `play`, which renders into `left` and
/// `right`: the left channel, then the right for a stereo output.
fn rig_block(
  ctx : DspContext,
  channels : @graph.Channels,
  play : () -> Unit,
  left : ArrayView[Float],
  right : ArrayView[Float],
) -> () -> Array[Double] {
  let size = ctx.block_size()
  let buffers = [left, right]
  let width = match channels {
    Mono => 1
    Stereo => 2
  }
  () => {
    play()
    Array::makei(width * size, i => buffers[i / size][i % size].to_double())
  }
}

///|
/// A rig playing `dsp`.
fn dsp_rig(dsp : @graph.AudioPatch[Ctl], ctx : DspContext) -> GraphRig {
  {
    block: rig_block(
      ctx,
      dsp.channels(),
      () => dsp.process(),
      dsp.left(),
      dsp.right(),
    ),
    set: (key, value) => {
      match key {
        Gate(_) => dsp.set_gate(key, value == 1.0)
        _ => dsp.set(key, value)
      }
    },
    set_all: writes => {
      dsp.apply(
        staged(key => dsp.control(key), key => dsp.gate_control(key), writes),
      )
    },
    last_rejection: () => dsp.last_rejection(),
  }
}

///|
/// `document` compiled with `ctl_bindings(document)` to a stereo output
/// when `stereo`, else a mono one.
fn graph_rig(
  document : @graph.Patch[Unit],
  stereo : Bool,
  ctx : DspContext,
) -> GraphRig raise {
  dsp_rig(
    @graph.AudioPatch(controlled(document), ctx, channels=rig_channels(stereo)),
    ctx,
  )
}

///|
/// A topology controller playing `document` with `bindings` to a stereo
/// output when `stereo`, else a mono one, and its `queue_topology_edits`.
fn controller_rig(
  document : @graph.Patch[Unit],
  bindings : Array[@graph.Binding[Ctl]],
  stereo : Bool,
  crossfade : Int32,
  ctx : DspContext,
) -> (
  GraphRig,
  (Array[@graph.PatchEdit]) -> Result[Unit, @graph.LivePatchEditError],
) raise {
  let controller = @graph.LivePatch(
    document.with_controls(bindings),
    ctx,
    crossfade_samples=crossfade,
    channels=rig_channels(stereo),
  )
  (
    {
      block: rig_block(
        ctx,
        controller.channels(),
        () => controller.process(),
        controller.left(),
        controller.right(),
      ),
      set: (key, value) => {
        match key {
          Gate(_) => controller.set_gate(key, value == 1.0)
          _ => controller.set(key, value)
        }
      },
      set_all: writes => {
        controller.apply(
          staged(
            key => controller.control(key),
            key => controller.gate_control(key),
            writes,
          ),
        )
      },
      last_rejection: () => controller.last_rejection(),
    },
    edits => Ok(controller.edit(edits)) catch { error => Err(error) },
  )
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
const ZERO_SAMPLE : Float = 0.0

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
