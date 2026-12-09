///|
/// Flat, field-less status returned by zero-allocation control updates.
/// Detailed off-thread diagnostics remain available via `last_rejection()`.
#derive(Debug, Eq)
pub(all) enum ControlStatus {
  Applied
  UnknownKey
  UnknownSlot
  InvalidParamValue
  InvalidGateValue
  InvalidValue
  CapacityExceeded
}

///|
pub extend ControlStatus with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlStatus with Eq::{not_equal, equal}

///|
pub impl Show for ControlStatus with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend ControlStatus with Show::{to_string, output}

///|
/// True when the control update was applied without rejection.
pub fn ControlStatus::is_applied(self : ControlStatus) -> Bool {
  self is Applied
}

///|
/// Convert a legacy `GraphControlError?` (`None` = applied) to `ControlStatus`.
pub fn ControlStatus::from_error(error : GraphControlError?) -> ControlStatus {
  match error {
    None => Applied
    Some(UnknownKey) => UnknownKey
    Some(UnknownSlot) => UnknownSlot
    Some(InvalidParamValue) => InvalidParamValue
    Some(InvalidGateValue) => InvalidGateValue
    Some(InvalidCellValue) => InvalidValue
    Some(BatchCapacityExceeded) => CapacityExceeded
  }
}

///|
/// Unified authoring, editing, and control-binding error for `Patch`.
#derive(Debug, Eq)
pub(all) suberror PatchError {
  Document(GraphDocumentError)
  Binding(ControlBindingError)
  CrossBuilderSignal
}

///|
pub extend PatchError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend PatchError with Eq::{not_equal, equal}

///|
pub impl Show for PatchError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend PatchError with Show::{to_string, output}

///|
/// Stage `value` for `slot` (human-friendly alias for `push`).
pub fn[K] ControlBatch::set(
  self : ControlBatch[K],
  slot : ControlSlot,
  value : Double,
) -> Unit {
  self.push(slot, value)
}

///|
/// Stage a gate-on event (`1.0`) for an ADSR gate `slot`.
pub fn[K] ControlBatch::gate_on(
  self : ControlBatch[K],
  slot : ControlSlot,
) -> Unit {
  self.push(slot, 1.0)
}

///|
/// Stage a gate-off event (`0.0`) for an ADSR gate `slot`.
pub fn[K] ControlBatch::gate_off(
  self : ControlBatch[K],
  slot : ControlSlot,
) -> Unit {
  self.push(slot, 0.0)
}

///|
/// Atomically check and apply `batch`, returning a flat zero-allocation
/// `ControlStatus`.
pub fn[K] Dsp::apply(self : Dsp[K], batch : ControlBatch[K]) -> ControlStatus {
  ControlStatus::from_error(self.set_all(batch))
}

///|
/// Reusable, immutable audio patch blueprint pairing named node wiring with
/// validated control bindings (ADR-0043).
pub struct Patch[K] {
  priv document : GraphDocument
  priv template : BoundTemplate[K]
}

///|
/// Build an uncontrolled `Patch[Unit]` from named nodes.
pub fn Patch::Patch(
  entries : Array[(String, DspNode)],
) -> Patch[Unit] raise PatchError {
  let document = GraphDocument::of(entries) catch { err => raise Document(err) }
  let analyzed = AnalyzedGraph::analyze(document)
  let template = BoundTemplate::of(analyzed, []) catch {
    err => raise Binding(err)
  }
  { document, template, }
}

///|
/// Attach control bindings to this patch, returning a `Patch[K2]` with the
/// same underlying wiring and validated bindings.
pub fn[K, K2 : Eq] Patch::with_controls(
  self : Patch[K],
  bindings : Array[ControlBinding[K2]],
) -> Patch[K2] raise PatchError {
  let template = BoundTemplate::of(self.template.graph(), bindings) catch {
    err => raise Binding(err)
  }
  { document: self.document, template, }
}

///|
/// Return a new patch with topology `edits` applied and existing controls
/// re-validated against the updated wiring.
pub fn[K : Eq] Patch::edit(
  self : Patch[K],
  edits : Array[GraphTopologyEdit],
) -> Patch[K] raise PatchError {
  let document = self.document.edit(edits) catch { err => raise Document(err) }
  let binding_map = self.template.bindings()
  let raw_bindings : Array[ControlBinding[K]] = []
  for pair in binding_map.in_order() {
    let (key, bound) = pair
    let target : ControlTarget = match bound {
      Graph(pt, unit~, scale~) =>
        Graph(node=pt.node(), param=pt.param(), unit~, scale~)
      Gate(gt) => Gate(node=gt.node())
      Cell(cell_ref, name~, least~, greatest~) => {
        let initial = binding_map.cells[cell_ref.index].initial
        Cell(name~, least~, greatest~, initial~)
      }
    }
    raw_bindings.push(ControlBinding::ControlBinding(key~, target~))
  }
  let analyzed = AnalyzedGraph::analyze(document)
  let template = BoundTemplate::of(analyzed, raw_bindings) catch {
    err => raise Binding(err)
  }
  { document, template, }
}

///|
/// Look up a node in this patch by name.
#alias("_[_]")
pub fn[K] Patch::node(self : Patch[K], name : String) -> DspNode? {
  self.document.node(name)
}

///|
/// Resolve the control slot for `key`, or `None` if `key` is not bound.
pub fn[K : Eq] Patch::slot(self : Patch[K], key : K) -> ControlSlot? {
  self.template.slot(key)
}

///|
/// Resolve a host-side value cell reference by name.
pub fn[K] Patch::cell(self : Patch[K], name : String) -> CellRef? {
  self.template.cell(name)
}

///|
/// Inspect the validated control bindings of this patch.
pub fn[K] Patch::bindings(self : Patch[K]) -> ControlBindingMap[K] {
  self.template.bindings()
}

///|
/// Access the underlying `GraphDocument`.
pub fn[K] Patch::document(self : Patch[K]) -> GraphDocument {
  self.document
}

///|
/// Access the underlying `BoundTemplate[K]` for interop with `GraphEngine`,
/// `VoicePool`, and `Dsp::compile`.
pub fn[K] Patch::template(self : Patch[K]) -> BoundTemplate[K] {
  self.template
}

///|
/// Compile this patch into a standalone runtime instance for `context`.
pub fn[K] Patch::compile(
  self : Patch[K],
  context : @dsp.DspContext,
  channels~ : Channels = Mono,
) -> Dsp[K] raise GraphCompileError {
  Dsp::compile(self.template, context, channels~)
}

// ---------------------------------------------------------------------------
// PatchBuilder & Signal — variable-wired authoring with operator overloading
// ---------------------------------------------------------------------------

///|
priv enum BuilderNodeSpec {
  Constant(Double)
  Oscillator(Waveform, Double)
  OscillatorFrom(Int32, Waveform, Int32?)
  Noise(UInt32)
  Adsr(Double, Double, Double, Double)
  SamplePlayer(Double, Double, Double, Double?, Double?)
  Mix(Int32, Int32)
  Mul(Int32, Int32)
  Gain(Int32, Double)
  EnvelopeGain(Int32, Int32, Double)
  Biquad(Int32, BiquadMode, Double, Double)
  Delay(Int32, Double, Double?, Double?)
  Clip(Int32, Double)
  Pan(Int32, Double)
  StereoMixdown(Int32)
}

///|
priv struct BuilderNode {
  mut name : String?
  spec : BuilderNodeSpec
}

///|
priv enum PendingBinding[K] {
  NodeParam(K, Int32, GraphParam, ControlUnit, Double)
  NodeGate(K, Int32)
  HostValue(K, String, Double, Double, Double)
}

///|
/// Synchronous builder passed to `Patch::build`. Nodes are wired by `Signal[K]`
/// variable reference and controls are attached inline via `.bind(...)` and
/// `.bind_gate(...)`.
pub struct PatchBuilder[K] {
  priv nodes : Array[BuilderNode]
  priv bindings : Array[PendingBinding[K]]
  priv mut cross_builder : Bool
}

///|
/// A signal reference inside `Patch::build`. Supports `+` (mix), `*` (multiply),
/// `-` (invert / subtract), fluent processing methods, and inline control
/// bindings.
pub struct Signal[K] {
  priv builder : PatchBuilder[K]
  priv id : Int32
}

///|
fn[K] PatchBuilder::add_node(
  self : PatchBuilder[K],
  spec : BuilderNodeSpec,
) -> Signal[K] {
  let id = self.nodes.length()
  self.nodes.push({ name: None, spec, })
  { builder: self, id, }
}

///|
fn resolve_builder_names(nodes : Array[BuilderNode]) -> (Array[String], String) {
  let used : Map[String, Bool] = Map([])
  for entry in nodes {
    match entry.name {
      Some(explicit) => used[explicit] = true
      None => ()
    }
  }
  let names : Array[String] = []
  let mut next_auto = 0
  for entry in nodes {
    match entry.name {
      Some(explicit) => names.push(explicit)
      None => {
        let mut candidate = "n\{next_auto}"
        while used.contains(candidate) {
          next_auto = next_auto + 1
          candidate = "n\{next_auto}"
        }
        next_auto = next_auto + 1
        used[candidate] = true
        names.push(candidate)
      }
    }
  }
  let out_name = if !used.contains("out") {
    "out"
  } else {
    let mut k = 0
    let mut candidate = "__patch_out_0"
    while used.contains(candidate) {
      k = k + 1
      candidate = "__patch_out_\{k}"
    }
    candidate
  }
  (names, out_name)
}

///|
fn materialize_builder_node(
  spec : BuilderNodeSpec,
  names : Array[String],
) -> DspNode {
  match spec {
    Constant(value) => DspNode::constant(value)
    Oscillator(waveform, freq_hz) => DspNode::oscillator(waveform, freq_hz)
    OscillatorFrom(freq_id, waveform, phase_id) =>
      DspNode::oscillator_from(
        names[freq_id],
        waveform,
        phase?=phase_id.map(id => names[id]),
      )
    Noise(seed) => DspNode::noise(seed)
    Adsr(attack, decay, sustain, release) =>
      DspNode::adsr(attack~, decay~, sustain~, release~)
    SamplePlayer(number, pitch, speed, begin, end) =>
      DspNode::sample_player(number~, pitch~, speed~, begin?, end?)
    Mix(a, b) => DspNode::mix(names[a], names[b])
    Mul(a, b) => DspNode::mul(names[a], names[b])
    Gain(input, level) => DspNode::gain(names[input], level)
    EnvelopeGain(input, env, level) =>
      DspNode::envelope_gain(
        input=names[input],
        envelope=names[env],
        amount=level,
      )
    Biquad(input, mode, cutoff_hz, q) =>
      DspNode::biquad(input=names[input], mode~, cutoff_hz~, q~)
    Delay(input, max_delay, delay, feedback) =>
      DspNode::delay(input=names[input], max_delay~, delay?, feedback?)
    Clip(input, threshold) => DspNode::clip(names[input], threshold)
    Pan(input, position) => DspNode::pan(names[input], position)
    StereoMixdown(input) => DspNode::stereo_mixdown(names[input])
  }
}

///|
/// Build a `Patch[K]` by wiring `Signal[K]` values in a synchronous callback.
/// The returned `Signal[K]` is automatically connected to the patch output.
pub fn[K : Eq] Patch::build(
  f : (PatchBuilder[K]) -> Signal[K],
) -> Patch[K] raise PatchError {
  let builder : PatchBuilder[K] = {
    nodes: [],
    bindings: [],
    cross_builder: false,
  }
  let out_signal = f(builder)
  if builder.cross_builder || !physical_equal(out_signal.builder, builder) {
    raise CrossBuilderSignal
  }
  let (names, out_node_name) = resolve_builder_names(builder.nodes)
  let entries : Array[(String, DspNode)] = []
  for i in 0..<builder.nodes.length() {
    entries.push(
      (names[i], materialize_builder_node(builder.nodes[i].spec, names)),
    )
  }
  entries.push((out_node_name, DspNode::output(names[out_signal.id])))
  let document = GraphDocument::of(entries) catch { err => raise Document(err) }
  let bindings : Array[ControlBinding[K]] = []
  for pending in builder.bindings {
    match pending {
      NodeParam(key, id, param, unit, scale) =>
        bindings.push(
          ControlBinding::graph(key~, node=names[id], param~, unit~, scale~),
        )
      NodeGate(key, id) =>
        bindings.push(ControlBinding::gate(key~, node=names[id]))
      HostValue(key, name, min, max, default) =>
        bindings.push(
          ControlBinding::cell(
            key~,
            name~,
            least=min,
            greatest=max,
            initial=default,
          ),
        )
    }
  }
  let analyzed = AnalyzedGraph::analyze(document)
  let template = BoundTemplate::of(analyzed, bindings) catch {
    err => raise Binding(err)
  }
  { document, template, }
}

///|
/// Constant signal value.
pub fn[K] PatchBuilder::constant(
  self : PatchBuilder[K],
  value : Double,
) -> Signal[K] {
  self.add_node(Constant(value))
}

///|
/// Fixed-frequency oscillator with explicit `waveform` and `freq_hz`.
pub fn[K] PatchBuilder::oscillator(
  self : PatchBuilder[K],
  waveform~ : Waveform,
  freq_hz~ : Double,
) -> Signal[K] {
  self.add_node(Oscillator(waveform, freq_hz))
}

///|
/// Sine oscillator at `freq_hz`.
pub fn[K] PatchBuilder::sine(
  self : PatchBuilder[K],
  freq_hz : Double,
) -> Signal[K] {
  self.oscillator(waveform=Sine, freq_hz~)
}

///|
/// Sawtooth oscillator at `freq_hz`.
pub fn[K] PatchBuilder::saw(
  self : PatchBuilder[K],
  freq_hz : Double,
) -> Signal[K] {
  self.oscillator(waveform=Saw, freq_hz~)
}

///|
/// Square oscillator at `freq_hz`.
pub fn[K] PatchBuilder::square(
  self : PatchBuilder[K],
  freq_hz : Double,
) -> Signal[K] {
  self.oscillator(waveform=Square, freq_hz~)
}

///|
/// Triangle oscillator at `freq_hz`.
pub fn[K] PatchBuilder::triangle(
  self : PatchBuilder[K],
  freq_hz : Double,
) -> Signal[K] {
  self.oscillator(waveform=Triangle, freq_hz~)
}

///|
/// Oscillator driven by a frequency `Signal[K]` and optional phase modulation
/// `Signal[K]`.
pub fn[K] PatchBuilder::oscillator_from(
  self : PatchBuilder[K],
  freq : Signal[K],
  waveform~ : Waveform,
  phase? : Signal[K],
) -> Signal[K] {
  let phase_ok = match phase {
    None => true
    Some(p) => physical_equal(self, p.builder)
  }
  if !physical_equal(self, freq.builder) || !phase_ok {
    self.cross_builder = true
    return self.add_node(Constant(0.0))
  }
  self.add_node(OscillatorFrom(freq.id, waveform, phase.map(p => p.id)))
}

///|
/// White noise generator.
pub fn[K] PatchBuilder::noise(
  self : PatchBuilder[K],
  seed~ : UInt32 = 1U,
) -> Signal[K] {
  self.add_node(Noise(seed))
}

///|
/// ADSR envelope generator; times are in seconds and sustain is in `0.0..1.0`.
pub fn[K] PatchBuilder::adsr(
  self : PatchBuilder[K],
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
) -> Signal[K] {
  self.add_node(Adsr(attack, decay, sustain, release))
}

///|
/// Sample player reading from the compile context's `SampleStore`.
pub fn[K] PatchBuilder::sample_player(
  self : PatchBuilder[K],
  number~ : Double,
  pitch~ : Double,
  speed~ : Double,
  begin? : Double,
  end? : Double,
) -> Signal[K] {
  self.add_node(SamplePlayer(number, pitch, speed, begin, end))
}

///|
/// Declare a host-side control value (e.g., per-voice gain, pan, or send).
pub fn[K] PatchBuilder::value(
  self : PatchBuilder[K],
  key~ : K,
  name~ : String,
  min~ : Double,
  max~ : Double,
  default~ : Double,
) -> Unit {
  self.bindings.push(HostValue(key, name, min, max, default))
}

///|
/// Mix two signals (`a + b`).
pub impl[K] Add for Signal[K] with fn add(self, other) {
  if !physical_equal(self.builder, other.builder) {
    self.builder.cross_builder = true
    return self
  }
  self.builder.add_node(Mix(self.id, other.id))
}

///|
/// Multiply two signals sample-wise (`a * b`), e.g. `osc * env`.
pub impl[K] Mul for Signal[K] with fn mul(self, other) {
  if !physical_equal(self.builder, other.builder) {
    self.builder.cross_builder = true
    return self
  }
  self.builder.add_node(Mul(self.id, other.id))
}

///|
/// Invert signal polarity (`-signal`).
pub impl[K] Neg for Signal[K] with fn neg(self) {
  self.gain(-1.0)
}

///|
/// Subtract two signals (`a - b`).
pub impl[K] Sub for Signal[K] with fn sub(self, other) {
  self + -other
}

///|
/// Scale signal amplitude by `level`.
pub fn[K] Signal::gain(self : Signal[K], level : Double) -> Signal[K] {
  self.builder.add_node(Gain(self.id, level))
}

///|
/// Apply an envelope signal and gain level in one node.
pub fn[K] Signal::envelope_gain(
  self : Signal[K],
  envelope~ : Signal[K],
  level~ : Double,
) -> Signal[K] {
  if !physical_equal(self.builder, envelope.builder) {
    self.builder.cross_builder = true
    return self
  }
  self.builder.add_node(EnvelopeGain(self.id, envelope.id, level))
}

///|
/// Filter the signal through a biquad filter.
pub fn[K] Signal::biquad(
  self : Signal[K],
  mode~ : BiquadMode,
  cutoff_hz~ : Double,
  q~ : Double,
) -> Signal[K] {
  self.builder.add_node(Biquad(self.id, mode, cutoff_hz, q))
}

///|
/// Low-pass biquad filter.
pub fn[K] Signal::lowpass(
  self : Signal[K],
  cutoff_hz~ : Double,
  q~ : Double,
) -> Signal[K] {
  self.biquad(mode=LowPass, cutoff_hz~, q~)
}

///|
/// High-pass biquad filter.
pub fn[K] Signal::highpass(
  self : Signal[K],
  cutoff_hz~ : Double,
  q~ : Double,
) -> Signal[K] {
  self.biquad(mode=HighPass, cutoff_hz~, q~)
}

///|
/// Band-pass biquad filter.
pub fn[K] Signal::bandpass(
  self : Signal[K],
  cutoff_hz~ : Double,
  q~ : Double,
) -> Signal[K] {
  self.biquad(mode=BandPass, cutoff_hz~, q~)
}

///|
/// Fixed delay line; times are in seconds.
pub fn[K] Signal::delay(
  self : Signal[K],
  max_delay~ : Double,
  delay? : Double,
  feedback? : Double,
) -> Signal[K] {
  self.builder.add_node(Delay(self.id, max_delay, delay, feedback))
}

///|
/// Hard-clip the signal symmetrically at `±threshold`.
pub fn[K] Signal::clip(self : Signal[K], threshold : Double) -> Signal[K] {
  self.builder.add_node(Clip(self.id, threshold))
}

///|
/// Pan a mono signal to stereo (`-1.0` left, `0.0` center, `1.0` right).
pub fn[K] Signal::pan(self : Signal[K], position : Double) -> Signal[K] {
  self.builder.add_node(Pan(self.id, position))
}

///|
/// Sum a stereo signal to mono.
pub fn[K] Signal::stereo_mixdown(self : Signal[K]) -> Signal[K] {
  self.builder.add_node(StereoMixdown(self.id))
}

///|
/// Map a bipolar signal in `[-1.0, 1.0]` to `[lo, hi]`.
pub fn[K] Signal::range(
  self : Signal[K],
  lo : Double,
  hi : Double,
) -> Signal[K] {
  let half = (hi - lo) * 0.5
  let mid = (hi + lo) * 0.5
  self.gain(half) + self.builder.constant(mid)
}

///|
/// Linearly map a signal from `[in_lo, in_hi]` to `[out_lo, out_hi]`.
pub fn[K] Signal::lin_map(
  self : Signal[K],
  in_lo~ : Double,
  in_hi~ : Double,
  out_lo~ : Double,
  out_hi~ : Double,
) -> Signal[K] {
  let span = in_hi - in_lo
  if span == 0.0 {
    self.builder.constant(out_lo)
  } else {
    let scale = (out_hi - out_lo) / span
    let offset = out_lo - in_lo * scale
    self.gain(scale) + self.builder.constant(offset)
  }
}

///|
/// Assign an explicit name to this node (useful for `Patch::edit` and
/// inspection). May be called before or after wiring downstream signals.
pub fn[K] Signal::named(self : Signal[K], name : String) -> Signal[K] {
  self.builder.nodes[self.id].name = Some(name)
  self
}

///|
/// Bind control `key` to `param` on this signal's node.
pub fn[K] Signal::bind(
  self : Signal[K],
  key : K,
  param : GraphParam,
  unit~ : ControlUnit = Linear,
  scale~ : Double = 1.0,
) -> Signal[K] {
  self.builder.bindings.push(NodeParam(key, self.id, param, unit, scale))
  self
}

///|
/// Bind control `key` to this ADSR signal's gate.
pub fn[K] Signal::bind_gate(self : Signal[K], key : K) -> Signal[K] {
  self.builder.bindings.push(NodeGate(key, self.id))
  self
}
