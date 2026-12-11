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
  priv document : GraphDocument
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
  { document, template, }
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
  let document = self.document.edit(edits)
  let raw_bindings = extract_raw_bindings(self.template.bindings())
  let analyzed = AnalyzedGraph::analyze(document)
  let template = BoundTemplate::of(analyzed, raw_bindings)
  { document, template, }
}

///|
/// Number of nodes declared in this patch.
pub fn[K] Patch::length(self : Patch[K]) -> Int32 {
  self.document.length()
}

///|
/// Look up a node in this patch by name.
#alias("_[_]")
pub fn[K] Patch::node(self : Patch[K], name : String) -> Node? {
  self.document.node(name)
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
  self.document.entries()
}

///|
/// True when `name` is an active node in this patch.
pub fn[K] Patch::contains_node(self : Patch[K], name : String) -> Bool {
  self.document.contains_node(name)
}

///|
/// True when a prior topology edit removed a node named `name`.
pub fn[K] Patch::contains_retired_node(self : Patch[K], name : String) -> Bool {
  self.document.contains_retired_node(name)
}

///|
/// Authoring revision of this patch (starts at 0 and increments on each `edit`).
pub fn[K] Patch::revision(self : Patch[K]) -> @identity.Revision {
  self.document.revision()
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
  mut name : String?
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
  self.nodes.push({ name: None, spec, })
  { builder: self, id, }
}

///|
fn[K] PatchBuilder::add_stereo_node(
  self : PatchBuilder[K],
  spec : BuilderNodeSpec,
) -> StereoSignal[K] {
  let id = self.nodes.length()
  self.nodes.push({ name: None, spec, })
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
fn resolve_builder_names(nodes : Array[BuilderNode]) -> (Array[String], String) {
  let used : Map[String, Bool] = Map([])
  for entry in nodes {
    if entry.spec is ForwardRef(_) {
      continue
    }
    match entry.name {
      Some(explicit) => used[explicit] = true
      None => ()
    }
  }
  let names : Array[String] = Array::make(nodes.length(), "")
  let mut next_auto = 0
  for i, entry in nodes {
    if entry.spec is ForwardRef(_) {
      continue
    }
    match entry.name {
      Some(explicit) => names[i] = explicit
      None => {
        let mut candidate = "n\{next_auto}"
        while used.contains(candidate) {
          next_auto = next_auto + 1
          candidate = "n\{next_auto}"
        }
        next_auto = next_auto + 1
        used[candidate] = true
        names[i] = candidate
      }
    }
  }
  for i, entry in nodes {
    if entry.spec is ForwardRef(_) {
      let target = resolve_forward_target(nodes, i)
      if target >= 0 {
        names[i] = names[target]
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
) -> Node {
  match spec {
    ForwardRef(_) => abort("ForwardRef should not be materialized")
    Constant(value) => Node::constant(value)
    Param(default) => Node::param(default)
    Oscillator(freq_id, waveform, phase_id) =>
      Node::oscillator_from(
        names[freq_id],
        waveform,
        phase?=phase_id.map(id => names[id]),
      )
    Noise(seed) => Node::noise(seed)
    Adsr(attack, decay, sustain, release) =>
      Node::adsr(attack~, decay~, sustain~, release~)
    SamplePlayer(number, pitch, speed, begin, end) =>
      Node::sample_player(number~, pitch~, speed~, begin?, end?)
    Mix(a, b) => Node::mix(names[a], names[b])
    Mul(a, b) => Node::mul(names[a], names[b])
    Gain(input, level) => Node::gain(names[input], level)
    EnvelopeGain(input, env, level) =>
      Node::envelope_gain(input=names[input], envelope=names[env], level~)
    Biquad(input, mode, cutoff_hz, q) =>
      Node::biquad(input=names[input], mode~, cutoff_hz~, q~)
    Delay(input, max_delay, delay, feedback) =>
      Node::delay(input=names[input], max_delay~, delay?, feedback?)
    Clip(input, threshold) => Node::clip(names[input], threshold)
    Pan(input, position) => Node::pan(names[input], position)
    StereoMixdown(input) => Node::stereo_mixdown(names[input])
  }
}

///|
fn[K : Eq] finalize_builder_patch(
  builder : PatchBuilder[K],
  out_builder : PatchBuilder[K],
  out_id : Int32,
) -> Patch[K] raise PatchError {
  if builder.cross_builder ||
    !physical_equal(out_builder, builder) ||
    out_id < 0 {
    raise CrossBuilderSignal
  }
  let (names, out_node_name) = resolve_builder_names(builder.nodes)
  let entries : Array[(String, Node)] = []
  for i in 0..<builder.nodes.length() {
    if builder.nodes[i].spec is ForwardRef(_) {
      continue
    }
    entries.push(
      (names[i], materialize_builder_node(builder.nodes[i].spec, names)),
    )
  }
  entries.push((out_node_name, Node::output(names[out_id])))
  let document = GraphDocument::of(entries)
  let bindings : Array[Binding[K]] = []
  for pending in builder.bindings {
    match pending {
      NodeParam(key, id, param, unit, scale) =>
        bindings.push(
          Binding::param(key~, node=names[id], param~, unit~, scale~),
        )
      NodeGate(key, id) => bindings.push(Binding::gate(key~, node=names[id]))
      HostValue(key, name, min, max, default) =>
        bindings.push(Binding::value(key~, name~, min~, max~, default~))
    }
  }
  let analyzed = AnalyzedGraph::analyze(document)
  let template = BoundTemplate::of(analyzed, bindings)
  { document, template, }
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
  self.nodes.push({ name: None, spec: ForwardRef(target=-1), })
  let out = step({ builder: self, id: slot, })
  if !physical_equal(self, out.builder) || out.id < 0 {
    return self.invalid_signal()
  }
  let resolved = resolve_forward_target(self.nodes, out.id)
  if resolved < 0 {
    return self.invalid_signal()
  }
  self.nodes[slot] = { name: None, spec: ForwardRef(target=resolved), }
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
  let span = from_max - from_min
  if span == 0.0 {
    self.builder.constant(to_min)
  } else {
    let scale = (to_max - to_min) / span
    let offset = to_min - from_min * scale
    self.gain(scale) + self.builder.constant(offset)
  }
}

///|
/// Assign an explicit name to this node (useful for `Patch::edit` and
/// inspection). May be called before or after wiring downstream signals.
pub fn[K] Signal::named(self : Signal[K], name : String) -> Signal[K] {
  if self.id >= 0 {
    self.builder.nodes[self.id].name = Some(name)
  }
  self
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
/// Assign an explicit name to this stereo node.
pub fn[K] StereoSignal::named(
  self : StereoSignal[K],
  name : String,
) -> StereoSignal[K] {
  if self.id >= 0 {
    self.builder.nodes[self.id].name = Some(name)
  }
  self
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

// ---------------------------------------------------------------------------
// Replay bridge
// ---------------------------------------------------------------------------

///|
/// The entry of `patch` named `root`, rebuilt through the tagless API,
/// enabling round-trip testing (`Patch` -> `replay` -> tagless interpreter).
/// Entries are rebuilt in authoring order. Returns `None` when no entry is
/// named `root`, or when `root` reaches a node that reads a later entry (a
/// feedback edge), a sample player, an oscillator with a phase input or an
/// envelope gain, which the tagless API does not express.
pub fn[K, T : ArithSym + DspSym + FilterSym + DelaySym + StereoSym] replay(
  patch : Patch[K],
  root~ : String,
) -> T? {
  let results : Map[String, T?] = Map([])
  let read = (input : String) => results.get(input).bind(value => value)
  for name, node in patch.document.entries {
    let value : T? = match node {
      Constant(value~) => Some(@dsp.ArithSym::constant(value))
      Param(default~) => Some(@dsp.ArithSym::constant(default))
      OscillatorFrom(input~, waveform~, phase=None) =>
        read(input).map(v => @dsp.DspSym::oscillator(v, waveform))
      OscillatorFrom(phase=Some(_), ..) => None
      Oscillator(waveform~, frequency~) =>
        Some(
          @dsp.DspSym::oscillator(@dsp.ArithSym::constant(frequency), waveform),
        )
      Noise(seed~) => Some(@dsp.DspSym::noise(seed))
      SamplePlayer(_) => None
      Adsr(attack~, decay~, sustain~, release~) =>
        Some(@dsp.DspSym::adsr(attack, decay, sustain, release))
      Biquad(input~, mode~, cutoff~, q~) =>
        read(input).map(v => @dsp.FilterSym::biquad(v, mode, cutoff, q))
      Delay(input~, max_delay~, delay_time~, feedback~) =>
        read(input).map(v => {
          @dsp.DelaySym::delay(v, max_delay, delay_time, feedback)
        })
      Gain(envelope=Some(_), ..) => None
      Gain(input~, envelope=None, amount~) =>
        read(input).map(v => @dsp.DspSym::gain(v, amount))
      Mul(left~, right~) =>
        match (read(left), read(right)) {
          (Some(a), Some(b)) => Some(@dsp.ArithSym::mul(a, b))
          _ => None
        }
      Mix(left~, right~) =>
        match (read(left), read(right)) {
          (Some(a), Some(b)) => Some(@dsp.ArithSym::mix(a, b))
          _ => None
        }
      Clip(input~, threshold~) =>
        read(input).map(v => @dsp.ArithSym::clip(v, threshold))
      Output(input~) => read(input).map(v => @dsp.DspSym::output(v))
      Pan(input~, position~) =>
        read(input).map(v => @dsp.StereoSym::pan(v, position))
      StereoMixDown(input~) =>
        read(input).map(v => @dsp.StereoSym::stereo_mixdown(v))
    }
    if name == root {
      return value
    }
    results[name] = value
  }
  None
}
