///|
/// Unified authoring, editing, and control-binding error for `Patch`.
#derive(Debug, Eq)
pub(all) suberror PatchError {
  InvalidNodeId(String)
  DuplicateNodeId(String)
  /// The node named first reads an input, named second, that names no entry.
  UnknownInput(String, String)
  /// Edit `Int32` of a batch cannot apply.
  Edit(Int32, PatchEditError)
  /// The node's parameter value lies outside its domain at every sample rate.
  InvalidParamValue(String, NodeParam, Double)
  UnknownNode(Int32, String)
  InvalidParamForNode(Int32, String, NodeParam)
  /// The binding binds a graph parameter an earlier binding of its key binds.
  DuplicateParamBinding(Int32, String, NodeParam)
  DuplicateValueBinding(Int32, String)
  InvalidValueRange(Int32, String)
  /// The binding's scale on a graph parameter is zero or not finite.
  InvalidScale(Int32)
  /// The binding targets a node that optimization eliminated.
  OrphanBinding(Int32, String)
  /// The binding gates a node that is not an envelope.
  InvalidGateNode(Int32, String)
  /// The binding gates an envelope an earlier binding of its key gates.
  DuplicateGateBinding(Int32, String)
  /// A key was bound to both a gate and a numeric parameter/value target.
  MixedGateAndParamBinding(Int32)
  CrossBuilderSignal
  InvalidRemapRange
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
/// Reusable, immutable audio patch blueprint pairing named node wiring with
/// validated control bindings (ADR-0043).
pub struct Patch[K] {
  priv document : GraphDocument?
  priv template : BoundTemplate[K]
}

///|
/// Build an uncontrolled `Patch[Unit]` from named nodes.
pub fn Patch::Patch(
  entries : Array[(String, Node)],
) -> Patch[Unit] raise PatchError {
  let document = GraphDocument::of(entries)
  let analyzed = AnalyzedGraph::analyze(document)
  let template = BoundTemplate::of(analyzed, [])
  { document: Some(document), template, }
}

///|
/// Attach control bindings to this patch, returning a `Patch[K2]` with the
/// same underlying wiring and validated bindings.
pub fn[K, K2 : Eq] Patch::with_controls(
  self : Patch[K],
  bindings : Array[Binding[K2]],
) -> Patch[K2] raise PatchError {
  let template = BoundTemplate::of(self.template.graph(), bindings)
  { document: self.document, template, }
}

///|
/// Return a new patch with topology `edits` applied and existing controls
/// re-validated against the updated wiring.
fn[K] extract_raw_bindings(binding_map : BindingMap[K]) -> Array[Binding[K]] {
  let raw_bindings : Array[Binding[K]] = []
  for pair in binding_map.in_order() {
    let (key, bound) = pair
    let target : ControlTarget = match bound {
      Param(pt, unit~, scale~) =>
        Param(node=pt.node(), param=pt.param(), unit~, scale~)
      Gate(gt) => Gate(node=gt.node())
      Value(cell_ref, name~, min~, max~) => {
        let default = binding_map.cells[cell_ref.index].initial
        Value(name~, min~, max~, default~)
      }
    }
    raw_bindings.push(Binding::Binding(key~, target~))
  }
  raw_bindings
}

///|
pub fn[K : Eq] Patch::edit(
  self : Patch[K],
  edits : Array[PatchEdit],
) -> Patch[K] raise PatchError {
  guard self.document is Some(doc) else {
    raise PatchError::InvalidNodeId("Patch::build patches are immutable")
  }
  let document = doc.edit(edits)
  let raw_bindings = extract_raw_bindings(self.template.bindings())
  let analyzed = AnalyzedGraph::analyze(document)
  let template = BoundTemplate::of(analyzed, raw_bindings)
  { document: Some(document), template, }
}

///|
/// Number of nodes declared in this patch.
pub fn[K] Patch::length(self : Patch[K]) -> Int32 {
  match self.document {
    Some(doc) => doc.length()
    None => self.template.graph().raw().length()
  }
}

///|
/// Look up a node in this patch by name.
#alias("_[_]")
pub fn[K] Patch::node(self : Patch[K], name : String) -> Node? {
  self.document.bind(doc => doc.node(name))
}

///|
/// Resolve the numeric control handle for `key`, or `None` if `key` is unbound
/// or is a gate key.
pub fn[K : Eq] Patch::control(self : Patch[K], key : K) -> ParamHandle[K]? {
  self.template.control(key)
}

///|
/// Resolve the gate control handle for `key`, or `None` if `key` is unbound or
/// is not a gate key.
pub fn[K : Eq] Patch::gate_control(self : Patch[K], key : K) -> GateHandle[K]? {
  self.template.gate_control(key)
}

///|
/// The statically inferred `SignalRate` of the live node named `name`, or
/// `None` if `name` does not exist or was eliminated by optimization.
pub fn[K] Patch::node_rate(self : Patch[K], name : String) -> SignalRate? {
  let analyzed = self.template.graph().raw()
  analyzed
  .position(name)
  .bind(pos => analyzed.live_position(pos).map(live => analyzed.rate(live)))
}

///|
/// Resolve a host-side value cell reference by name.
pub fn[K] Patch::value(self : Patch[K], name : String) -> ValueRef? {
  self.template.value(name)
}

///|
/// Inspect the validated control bindings of this patch.
pub fn[K] Patch::bindings(self : Patch[K]) -> BindingMap[K] {
  self.template.bindings()
}

///|
/// Names of the ADSR envelope nodes in this patch.
pub fn[K] Patch::adsr_nodes(self : Patch[K]) -> ReadOnlyArray[String] {
  self.template.graph().adsr_nodes()
}

///|
/// Each node with its name, in authoring order.
pub fn[K] Patch::entries(self : Patch[K]) -> Array[(String, Node)] {
  match self.document {
    Some(doc) => doc.entries()
    None => []
  }
}

///|
/// True when `name` is an active node in this patch.
pub fn[K] Patch::contains_node(self : Patch[K], name : String) -> Bool {
  match self.document {
    Some(doc) => doc.contains_node(name)
    None => self.template.graph().raw().position(name) is Some(_)
  }
}

///|
/// True when a prior topology edit removed a node named `name`.
pub fn[K] Patch::contains_retired_node(self : Patch[K], name : String) -> Bool {
  match self.document {
    Some(doc) => doc.contains_retired_node(name)
    None => false
  }
}

///|
/// Authoring revision of this patch (starts at 0 and increments on each `edit`).
pub fn[K] Patch::revision(self : Patch[K]) -> @identity.Revision {
  match self.document {
    Some(doc) => doc.revision()
    None => @identity.Revision::zero()
  }
}

///|
/// True when `self` and `other` optimize to the exact same DSP topology.
pub fn[K1, K2] Patch::same_topology(
  self : Patch[K1],
  other : Patch[K2],
) -> Bool {
  self.template.graph() == other.template.graph()
}

// ---------------------------------------------------------------------------
// PatchBuilder & Signal — variable-wired authoring with operator overloading
// ---------------------------------------------------------------------------

///|
priv enum BuilderNodeSpec {
  ForwardRef(target~ : Int32)
  Constant(Double)
  Param(Double)
  Oscillator(Int32, Waveform, Int32?)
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
  spec : BuilderNodeSpec
}

///|
priv enum PendingBinding[K] {
  NodeParam(K, Int32, NodeParam, ControlUnit, Double)
  NodeGate(K, Int32)
  HostValue(K, String, Double, Double, Double)
}

///|
/// Synchronous builder passed to `Patch::build`. Nodes are wired by `Signal[K]`
/// variable reference; control-rate parameters are introduced via `b.param(...)`,
/// typed gate sources via `b.gate(...)`, and node parameter bindings via
/// `.bind(...)`.
pub struct PatchBuilder[K] {
  priv nodes : Array[BuilderNode]
  priv bindings : Array[PendingBinding[K]]
  priv mut cross_builder : Bool
  priv mut invalid_remap : Bool
}

///|
/// A mono (1-channel) signal reference inside `Patch::build` or
/// `Patch::build_stereo`. Supports `+` (mix), `*` (multiply),
/// `-` (invert / subtract), fluent mono processing methods, `pan` into a
/// `StereoSignal[K]`, and inline control bindings.
pub struct Signal[K] {
  priv builder : PatchBuilder[K]
  priv id : Int32
}

///|
/// A stereo (2-channel) signal reference inside `Patch::build_stereo`.
/// Produced by `Signal::pan` and accepted by channel-preserving processors
/// (`gain`, `biquad`/`lowpass`/`highpass`/`bandpass`, `delay`, `clip`), or
/// summed back to mono via `mixdown`.
pub struct StereoSignal[K] {
  priv builder : PatchBuilder[K]
  priv id : Int32
}

///|
/// A typed gate control source inside `Patch::build`. Pass to
/// `PatchBuilder::adsr(gate~, ...)` so only envelopes can be gated.
pub struct GateSignal[K] {
  priv builder : PatchBuilder[K]
  priv key : K
}

///|
fn[K] PatchBuilder::invalid_signal(self : PatchBuilder[K]) -> Signal[K] {
  self.cross_builder = true
  { builder: self, id: -1, }
}

///|
fn[K] PatchBuilder::invalid_stereo_signal(
  self : PatchBuilder[K],
) -> StereoSignal[K] {
  self.cross_builder = true
  { builder: self, id: -1, }
}

///|
fn[K] PatchBuilder::add_node(
  self : PatchBuilder[K],
  spec : BuilderNodeSpec,
) -> Signal[K] {
  let id = self.nodes.length()
  self.nodes.push({ spec, })
  { builder: self, id, }
}

///|
fn[K] PatchBuilder::add_stereo_node(
  self : PatchBuilder[K],
  spec : BuilderNodeSpec,
) -> StereoSignal[K] {
  let id = self.nodes.length()
  self.nodes.push({ spec, })
  { builder: self, id, }
}

///|
fn resolve_forward_target(nodes : Array[BuilderNode], start : Int32) -> Int32 {
  let mut cur = start
  let mut steps = 0
  while cur >= 0 && steps <= nodes.length() {
    match nodes[cur].spec {
      ForwardRef(target~) => {
        cur = target
        steps += 1
      }
      _ => return cur
    }
  }
  -1
}

///|
fn materialize_indexed_node(
  spec : BuilderNodeSpec,
  dense : FixedArray[Int32],
) -> @model.DspNode[Int32] {
  match spec {
    ForwardRef(_) => abort("ForwardRef should not be materialized")
    Constant(value) => @model.DspNode::constant(value)
    Param(default) => @model.DspNode::param(default)
    Oscillator(freq_id, waveform, phase_id) =>
      @model.DspNode::oscillator_from(
        dense[freq_id],
        waveform,
        phase?=phase_id.map(id => dense[id]),
      )
    Noise(seed) => @model.DspNode::noise(seed)
    Adsr(attack, decay, sustain, release) =>
      @model.DspNode::adsr(attack~, decay~, sustain~, release~)
    SamplePlayer(number, pitch, speed, begin, end) =>
      @model.DspNode::sample_player(number~, pitch~, speed~, begin?, end?)
    Mix(a, b) => @model.DspNode::mix(dense[a], dense[b])
    Mul(a, b) => @model.DspNode::mul(dense[a], dense[b])
    Gain(input, level) => @model.DspNode::gain(dense[input], level)
    EnvelopeGain(input, env, level) =>
      @model.DspNode::envelope_gain(
        input=dense[input],
        envelope=dense[env],
        level~,
      )
    Biquad(input, mode, cutoff_hz, q) =>
      @model.DspNode::biquad(input=dense[input], mode~, cutoff_hz~, q~)
    Delay(input, max_delay, delay, feedback) =>
      @model.DspNode::delay(input=dense[input], max_delay~, delay?, feedback?)
    Clip(input, threshold) => @model.DspNode::clip(dense[input], threshold)
    Pan(input, position) => @model.DspNode::pan(dense[input], position)
    StereoMixdown(input) => @model.DspNode::stereo_mixdown(dense[input])
  }
}

///|
fn[K : Eq] finalize_builder_patch(
  builder : PatchBuilder[K],
  out_builder : PatchBuilder[K],
  out_id : Int32,
) -> Patch[K] raise PatchError {
  if builder.invalid_remap {
    raise InvalidRemapRange
  }
  if builder.cross_builder ||
    !physical_equal(out_builder, builder) ||
    out_id < 0 {
    raise CrossBuilderSignal
  }
  let count = builder.nodes.length()
  let dense = FixedArray::make(count, -1)
  let mut next_dense = 0
  for i in 0..<count {
    if !(builder.nodes[i].spec is ForwardRef(_)) {
      dense[i] = next_dense
      next_dense += 1
    }
  }
  for i in 0..<count {
    if builder.nodes[i].spec is ForwardRef(_) {
      let target = resolve_forward_target(builder.nodes, i)
      if target < 0 {
        raise CrossBuilderSignal
      }
      dense[i] = dense[target]
    }
  }
  let ir_nodes : Array[@model.DspNode[Int32]] = Array(capacity=next_dense + 1)
  for i in 0..<count {
    if builder.nodes[i].spec is ForwardRef(_) {
      continue
    }
    let ir_node = materialize_indexed_node(builder.nodes[i].spec, dense)
    if @model.invalid_param(ir_node) is Some((param, value)) {
      raise InvalidParamValue("n\{dense[i]}", param, value)
    }
    ir_nodes.push(ir_node)
  }
  ir_nodes.push(@model.DspNode::output(dense[out_id]))
  let (raw_analyzed, positions) = @template.AnalyzedGraph::analyze_indexed(
    ir_nodes,
  )
  let analyzed : AnalyzedGraph = { raw: raw_analyzed, }
  let indexed_bindings : Array[IndexedBinding[K]] = Array(
    capacity=builder.bindings.length(),
  )
  for pending in builder.bindings {
    match pending {
      NodeParam(key, id, param, unit, scale) =>
        indexed_bindings.push({
          key,
          target: Param(position=positions[dense[id]], param~, unit~, scale~),
        })
      NodeGate(key, id) =>
        indexed_bindings.push({
          key,
          target: Gate(position=positions[dense[id]]),
        })
      HostValue(key, name, min, max, default) =>
        indexed_bindings.push({
          key,
          target: Value(name~, min~, max~, default~),
        })
    }
  }
  let template = BoundTemplate::of_indexed(analyzed, indexed_bindings)
  { document: None, template, }
}

///|
/// Build a mono `Patch[K]` by wiring `Signal[K]` values in a synchronous
/// callback. The returned `Signal[K]` is automatically connected to the patch
/// output.
pub fn[K : Eq] Patch::build(
  f : (PatchBuilder[K]) -> Signal[K],
) -> Patch[K] raise PatchError {
  let builder : PatchBuilder[K] = {
    nodes: [],
    bindings: [],
    cross_builder: false,
    invalid_remap: false,
  }
  let out_signal = f(builder)
  finalize_builder_patch(builder, out_signal.builder, out_signal.id)
}

///|
/// Build a stereo `Patch[K]` by wiring `Signal[K]` and `StereoSignal[K]`
/// values in a synchronous callback. The returned `StereoSignal[K]` is
/// automatically connected to the stereo patch output.
pub fn[K : Eq] Patch::build_stereo(
  f : (PatchBuilder[K]) -> StereoSignal[K],
) -> Patch[K] raise PatchError {
  let builder : PatchBuilder[K] = {
    nodes: [],
    bindings: [],
    cross_builder: false,
    invalid_remap: false,
  }
  let out_signal = f(builder)
  finalize_builder_patch(builder, out_signal.builder, out_signal.id)
}

///|
/// Constant signal value (`SignalRate::Constant`, eligible for constant folding).
pub fn[K] PatchBuilder::constant(
  self : PatchBuilder[K],
  value : Double,
) -> Signal[K] {
  self.add_node(Constant(value))
}

///|
/// Runtime-controllable parameter signal (`SignalRate::ControlRate`, never
/// constant-folded), bound to `key` with initial `default` value.
pub fn[K] PatchBuilder::param(
  self : PatchBuilder[K],
  key : K,
  default~ : Double,
  unit~ : ControlUnit = Linear,
  scale~ : Double = 1.0,
) -> Signal[K] {
  let signal = self.add_node(Param(default))
  self.bindings.push(NodeParam(key, signal.id, Value, unit, scale))
  signal
}

///|
/// Declare a typed gate control for `key`, to wire into `PatchBuilder::adsr`.
pub fn[K] PatchBuilder::gate(self : PatchBuilder[K], key : K) -> GateSignal[K] {
  { builder: self, key, }
}

///|
/// Oscillator driven by frequency `Signal[K]` (constant, control-rate, or
/// audio-rate) and optional phase modulation `Signal[K]`.

///|
/// Build a feedback loop by passing a forward-referenced `Signal[K]` to `step`
/// and wiring `step`'s returned signal back into that reference.
pub fn[K] PatchBuilder::feedback(
  self : PatchBuilder[K],
  step : (Signal[K]) -> Signal[K],
) -> Signal[K] {
  let slot = self.nodes.length()
  self.nodes.push({ spec: ForwardRef(target=-1), })
  let out = step({ builder: self, id: slot, })
  if !physical_equal(self, out.builder) || out.id < 0 {
    return self.invalid_signal()
  }
  let resolved = resolve_forward_target(self.nodes, out.id)
  if resolved < 0 {
    return self.invalid_signal()
  }
  self.nodes[slot] = { spec: ForwardRef(target=resolved), }
  { builder: self, id: resolved, }
}

///|
pub fn[K] PatchBuilder::oscillator(
  self : PatchBuilder[K],
  freq : Signal[K],
  waveform~ : Waveform,
  phase? : Signal[K],
) -> Signal[K] {
  let phase_ok = match phase {
    None => true
    Some(p) => physical_equal(self, p.builder) && p.id >= 0
  }
  if !physical_equal(self, freq.builder) || freq.id < 0 || !phase_ok {
    return self.invalid_signal()
  }
  self.add_node(Oscillator(freq.id, waveform, phase.map(p => p.id)))
}

///|
/// Sine oscillator driven by frequency `Signal[K]` (and optional phase modulation).
pub fn[K] PatchBuilder::sine(
  self : PatchBuilder[K],
  freq : Signal[K],
  phase? : Signal[K],
) -> Signal[K] {
  self.oscillator(freq, waveform=Sine, phase?)
}

///|
/// Sawtooth oscillator driven by frequency `Signal[K]` (and optional phase modulation).
pub fn[K] PatchBuilder::saw(
  self : PatchBuilder[K],
  freq : Signal[K],
  phase? : Signal[K],
) -> Signal[K] {
  self.oscillator(freq, waveform=Saw, phase?)
}

///|
/// Square oscillator driven by frequency `Signal[K]` (and optional phase modulation).
pub fn[K] PatchBuilder::square(
  self : PatchBuilder[K],
  freq : Signal[K],
  phase? : Signal[K],
) -> Signal[K] {
  self.oscillator(freq, waveform=Square, phase?)
}

///|
/// Triangle oscillator driven by frequency `Signal[K]` (and optional phase modulation).
pub fn[K] PatchBuilder::triangle(
  self : PatchBuilder[K],
  freq : Signal[K],
  phase? : Signal[K],
) -> Signal[K] {
  self.oscillator(freq, waveform=Triangle, phase?)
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
/// Pass `gate` from `PatchBuilder::gate(key)` to bind its gate directly.
pub fn[K] PatchBuilder::adsr(
  self : PatchBuilder[K],
  gate? : GateSignal[K],
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
) -> Signal[K] {
  let signal = self.add_node(Adsr(attack, decay, sustain, release))
  if gate is Some(g) {
    if !physical_equal(self, g.builder) {
      self.cross_builder = true
    } else {
      self.bindings.push(NodeGate(g.key, signal.id))
    }
  }
  signal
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
  if self.id < 0 || other.id < 0 || !physical_equal(self.builder, other.builder) {
    return self.builder.invalid_signal()
  }
  self.builder.add_node(Mix(self.id, other.id))
}

///|
/// Multiply two signals sample-wise (`a * b`), e.g. `osc * env`.
pub impl[K] Mul for Signal[K] with fn mul(self, other) {
  if self.id < 0 || other.id < 0 || !physical_equal(self.builder, other.builder) {
    return self.builder.invalid_signal()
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
  if self.id < 0 {
    return self
  }
  self.builder.add_node(Gain(self.id, level))
}

///|
/// Shape this signal's amplitude with `envelope` at peak `level` (defaults to `1.0`).
pub fn[K] Signal::apply_envelope(
  self : Signal[K],
  envelope : Signal[K],
  level~ : Double = 1.0,
) -> Signal[K] {
  if self.id < 0 ||
    envelope.id < 0 ||
    !physical_equal(self.builder, envelope.builder) {
    return self.builder.invalid_signal()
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
  if self.id < 0 {
    return self
  }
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
  if self.id < 0 {
    return self
  }
  self.builder.add_node(Delay(self.id, max_delay, delay, feedback))
}

///|
/// Hard-clip the signal symmetrically at `±threshold`.
pub fn[K] Signal::clip(self : Signal[K], threshold : Double) -> Signal[K] {
  if self.id < 0 {
    return self
  }
  self.builder.add_node(Clip(self.id, threshold))
}

///|
/// Pan a mono signal to stereo (`-1.0` left, `0.0` center, `1.0` right).
pub fn[K] Signal::pan(self : Signal[K], position : Double) -> StereoSignal[K] {
  if self.id < 0 {
    return self.builder.invalid_stereo_signal()
  }
  self.builder.add_stereo_node(Pan(self.id, position))
}

///|
/// Map a bipolar signal in `[-1.0, 1.0]` to `[min, max]`.
pub fn[K] Signal::map_bipolar(
  self : Signal[K],
  min~ : Double,
  max~ : Double,
) -> Signal[K] {
  let half = (max - min) * 0.5
  let mid = (max + min) * 0.5
  self.gain(half) + self.builder.constant(mid)
}

///|
/// Map a unit-range signal in `[0.0, 1.0]` (such as an ADSR envelope) to `[min, max]`.
pub fn[K] Signal::map_unit(
  self : Signal[K],
  min~ : Double,
  max~ : Double,
) -> Signal[K] {
  self.gain(max - min) + self.builder.constant(min)
}

///|
/// Linearly remap a signal from `[from_min, from_max]` to `[to_min, to_max]`.
pub fn[K] Signal::remap(
  self : Signal[K],
  from_min~ : Double,
  from_max~ : Double,
  to_min~ : Double,
  to_max~ : Double,
) -> Signal[K] {
  if self.id < 0 {
    return self
  }
  let span = from_max - from_min
  if span == 0.0 ||
    !span.is_finite() ||
    !from_min.is_finite() ||
    !from_max.is_finite() ||
    !to_min.is_finite() ||
    !to_max.is_finite() {
    self.builder.invalid_remap = true
    return self.builder.invalid_signal()
  }
  let scale = (to_max - to_min) / span
  let offset = to_min - from_min * scale
  self.gain(scale) + self.builder.constant(offset)
}

///|
/// Bind control `key` to `param` on this signal's node.
pub fn[K] Signal::bind(
  self : Signal[K],
  key : K,
  param : NodeParam,
  unit~ : ControlUnit = Linear,
  scale~ : Double = 1.0,
) -> Signal[K] {
  if self.id >= 0 {
    self.builder.bindings.push(NodeParam(key, self.id, param, unit, scale))
  }
  self
}

///|
/// Sum a stereo signal back to mono.
pub fn[K] StereoSignal::mixdown(self : StereoSignal[K]) -> Signal[K] {
  if self.id < 0 {
    return self.builder.invalid_signal()
  }
  self.builder.add_node(StereoMixdown(self.id))
}

///|
/// Invert stereo signal polarity (`-stereo`).
pub impl[K] Neg for StereoSignal[K] with fn neg(self) {
  self.gain(-1.0)
}

///|
/// Scale both stereo channels by `level`.
pub fn[K] StereoSignal::gain(
  self : StereoSignal[K],
  level : Double,
) -> StereoSignal[K] {
  if self.id < 0 {
    return self
  }
  self.builder.add_stereo_node(Gain(self.id, level))
}

///|
/// Filter both stereo channels through a matched biquad filter pair.
pub fn[K] StereoSignal::biquad(
  self : StereoSignal[K],
  mode~ : BiquadMode,
  cutoff_hz~ : Double,
  q~ : Double,
) -> StereoSignal[K] {
  if self.id < 0 {
    return self
  }
  self.builder.add_stereo_node(Biquad(self.id, mode, cutoff_hz, q))
}

///|
/// Stereo low-pass biquad filter.
pub fn[K] StereoSignal::lowpass(
  self : StereoSignal[K],
  cutoff_hz~ : Double,
  q~ : Double,
) -> StereoSignal[K] {
  self.biquad(mode=LowPass, cutoff_hz~, q~)
}

///|
/// Stereo high-pass biquad filter.
pub fn[K] StereoSignal::highpass(
  self : StereoSignal[K],
  cutoff_hz~ : Double,
  q~ : Double,
) -> StereoSignal[K] {
  self.biquad(mode=HighPass, cutoff_hz~, q~)
}

///|
/// Stereo band-pass biquad filter.
pub fn[K] StereoSignal::bandpass(
  self : StereoSignal[K],
  cutoff_hz~ : Double,
  q~ : Double,
) -> StereoSignal[K] {
  self.biquad(mode=BandPass, cutoff_hz~, q~)
}

///|
/// Stereo fixed delay line; times are in seconds.
pub fn[K] StereoSignal::delay(
  self : StereoSignal[K],
  max_delay~ : Double,
  delay? : Double,
  feedback? : Double,
) -> StereoSignal[K] {
  if self.id < 0 {
    return self
  }
  self.builder.add_stereo_node(Delay(self.id, max_delay, delay, feedback))
}

///|
/// Hard-clip both stereo channels symmetrically at `±threshold`.
pub fn[K] StereoSignal::clip(
  self : StereoSignal[K],
  threshold : Double,
) -> StereoSignal[K] {
  if self.id < 0 {
    return self
  }
  self.builder.add_stereo_node(Clip(self.id, threshold))
}

///|
/// Bind control `key` to `param` on this stereo signal's node.
pub fn[K] StereoSignal::bind(
  self : StereoSignal[K],
  key : K,
  param : NodeParam,
  unit~ : ControlUnit = Linear,
  scale~ : Double = 1.0,
) -> StereoSignal[K] {
  if self.id >= 0 {
    self.builder.bindings.push(NodeParam(key, self.id, param, unit, scale))
  }
  self
}
