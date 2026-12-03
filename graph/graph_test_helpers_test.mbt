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
/// The error `GraphDocument::of(entries)` raises, or `None` if it accepts them.
fn document_error(
  entries : Array[(String, @graph.DspNode)],
) -> @graph.GraphDocumentError? {
  ignore(@graph.GraphDocument::of(entries)) catch {
    error => return Some(error)
  }
  None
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
/// A topology controller playing `document` with `ctl_bindings(document)`.
fn ctl_controller(
  document : @graph.GraphDocument,
  context : DspContext,
  crossfade_samples? : Int32,
) -> @graph.DspTopologyController[Ctl] raise {
  @graph.DspTopologyController::from_document(
    document,
    ctl_bindings(document),
    context,
    crossfade_samples?,
  )
}

///|
/// The terminal-stereo counterpart of `ctl_controller`.
fn ctl_stereo_controller(
  document : @graph.GraphDocument,
  context : DspContext,
  crossfade_samples? : Int32,
) -> @graph.StereoDspTopologyController[Ctl] raise {
  @graph.StereoDspTopologyController::from_document(
    document,
    ctl_bindings(document),
    context,
    crossfade_samples?,
  )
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
const NEGATIVE_MIX_SAMPLE : Double = -0.1

///|
const MIXED_SAMPLE : Double = 0.15

///|
const HALF_GAIN : Double = 0.5

///|
const CLIP_THRESHOLD : Double = 0.2

///|
const LOWPASS_CUTOFF : Double = 1000.0

///|
const LOWPASS_Q : Double = 0.707

///|
const INVALID_NYQUIST_CUTOFF : Double = 24000.0

///|
const ADSR_ATTACK : Double = 0.001

///|
const ADSR_DECAY : Double = 0.001

///|
const ADSR_SUSTAIN_LEVEL : Double = 0.25

///|
const ADSR_RELEASE : Double = 0.002

///|
const MAX_DELAY : Double = 4.0 / STANDARD_SAMPLE_RATE

///|
const DELAY_TIME : Double = 2.0 / STANDARD_SAMPLE_RATE

///|
const DELAY_FEEDBACK : Double = 0.5

///|
const CLAMPED_HIGH_DELAY_FEEDBACK : Double = 0.995

///|
const CLAMPED_LOW_DELAY_FEEDBACK : Double = -0.995

///|
const INVALID_DELAY_FEEDBACK : Double = 1.0

///|
const PAN_HARD_LEFT : Double = -1.0

///|
const PAN_CENTER : Double = 0.0

///|
const PAN_HARD_RIGHT : Double = 1.0

///|
const PAN_CENTER_GAIN : Double = 0.7071067811865476

///|
const STEREO_CLIP_THRESHOLD : Double = 0.25
