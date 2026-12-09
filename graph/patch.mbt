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
  let analyzed = AnalyzedGraph::analyze(self.document)
  let template = BoundTemplate::of(analyzed, bindings) catch {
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
  let raw_bindings : Array[ControlBinding[K]] = []
  for pair in self.template.bindings().in_order() {
    let (key, bound) = pair
    let target : ControlTarget = match bound {
      Graph(pt, unit~, scale~) =>
        Graph(node=pt.node(), param=pt.param(), unit~, scale~)
      Gate(gt) => Gate(node=gt.node())
      Cell(_, name~, least~, greatest~) => {
        let initial = self.template
          .bindings()
          .default_value(key)
          .unwrap_or(least)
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
priv struct BuilderNode {
  mut name : String
  node : DspNode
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
  node : DspNode,
) -> Signal[K] {
  let id = self.nodes.length()
  self.nodes.push({ name: "n\{id}", node, })
  { builder: self, id, }
}

///|
fn[K] PatchBuilder::node_name(self : PatchBuilder[K], id : Int32) -> String {
  self.nodes[id].name
}

///|
/// Build a `Patch[K]` by wiring `Signal[K]` values in a synchronous callback.
/// The returned `Signal[K]` is automatically connected to the patch output.
pub fn[K : Eq] Patch::build(
  f : (PatchBuilder[K]) -> Signal[K],
) -> Patch[K] raise PatchError {
  let builder : PatchBuilder[K] = { nodes: [], bindings: [], }
  let out_signal = f(builder)
  let out_name = builder.node_name(out_signal.id)
  let entries : Array[(String, DspNode)] = []
  for entry in builder.nodes {
    entries.push((entry.name, entry.node))
  }
  entries.push(("out", DspNode::output(out_name)))
  let document = GraphDocument::of(entries) catch { err => raise Document(err) }
  let bindings : Array[ControlBinding[K]] = []
  for pending in builder.bindings {
    match pending {
      NodeParam(key, id, param, unit, scale) =>
        bindings.push(
          ControlBinding::graph(
            key~,
            node=builder.node_name(id),
            param~,
            unit~,
            scale~,
          ),
        )
      NodeGate(key, id) =>
        bindings.push(ControlBinding::gate(key~, node=builder.node_name(id)))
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
  self.add_node(DspNode::constant(value))
}

///|
/// Fixed-frequency oscillator with explicit `waveform` and `freq_hz`.
pub fn[K] PatchBuilder::oscillator(
  self : PatchBuilder[K],
  waveform~ : Waveform,
  freq_hz~ : Double,
) -> Signal[K] {
  self.add_node(DspNode::oscillator(waveform, freq_hz))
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
  let phase_name = phase.map(p => self.node_name(p.id))
  self.add_node(
    DspNode::oscillator_from(
      self.node_name(freq.id),
      waveform,
      phase?=phase_name,
    ),
  )
}

///|
/// White noise generator.
pub fn[K] PatchBuilder::noise(
  self : PatchBuilder[K],
  seed~ : UInt32 = 1U,
) -> Signal[K] {
  self.add_node(DspNode::noise(seed))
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
  self.add_node(DspNode::adsr(attack~, decay~, sustain~, release~))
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
  self.add_node(DspNode::sample_player(number~, pitch~, speed~, begin?, end?))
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
  self.builder.add_node(
    DspNode::mix(
      self.builder.node_name(self.id),
      self.builder.node_name(other.id),
    ),
  )
}

///|
/// Multiply two signals sample-wise (`a * b`), e.g. `osc * env`.
pub impl[K] Mul for Signal[K] with fn mul(self, other) {
  self.builder.add_node(
    DspNode::mul(
      self.builder.node_name(self.id),
      self.builder.node_name(other.id),
    ),
  )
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
  self.builder.add_node(DspNode::gain(self.builder.node_name(self.id), level))
}

///|
/// Apply an envelope signal and gain level in one node.
pub fn[K] Signal::envelope_gain(
  self : Signal[K],
  envelope~ : Signal[K],
  level~ : Double,
) -> Signal[K] {
  self.builder.add_node(
    DspNode::envelope_gain(
      input=self.builder.node_name(self.id),
      envelope=self.builder.node_name(envelope.id),
      amount=level,
    ),
  )
}

///|
/// Filter the signal through a biquad filter.
pub fn[K] Signal::biquad(
  self : Signal[K],
  mode~ : BiquadMode,
  cutoff_hz~ : Double,
  q~ : Double,
) -> Signal[K] {
  self.builder.add_node(
    DspNode::biquad(
      input=self.builder.node_name(self.id),
      mode~,
      cutoff_hz~,
      q~,
    ),
  )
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
  self.builder.add_node(
    DspNode::delay(
      input=self.builder.node_name(self.id),
      max_delay~,
      delay?,
      feedback?,
    ),
  )
}

///|
/// Hard-clip the signal symmetrically at `±threshold`.
pub fn[K] Signal::clip(self : Signal[K], threshold : Double) -> Signal[K] {
  self.builder.add_node(
    DspNode::clip(self.builder.node_name(self.id), threshold),
  )
}

///|
/// Pan a mono signal to stereo (`-1.0` left, `0.0` center, `1.0` right).
pub fn[K] Signal::pan(self : Signal[K], position : Double) -> Signal[K] {
  self.builder.add_node(DspNode::pan(self.builder.node_name(self.id), position))
}

///|
/// Sum a stereo signal to mono.
pub fn[K] Signal::stereo_mixdown(self : Signal[K]) -> Signal[K] {
  self.builder.add_node(
    DspNode::stereo_mixdown(self.builder.node_name(self.id)),
  )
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
/// inspection). Note: call `.named(...)` before passing this signal as an
/// input to downstream nodes so downstream references use the explicit name.
pub fn[K] Signal::named(self : Signal[K], name : String) -> Signal[K] {
  self.builder.nodes[self.id].name = name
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
