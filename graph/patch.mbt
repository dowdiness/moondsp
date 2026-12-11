///|
/// Unified authoring and control-binding error for `Patch`.
#derive(Debug, Eq)
pub(all) suberror PatchError {
  /// The node's parameter value lies outside its domain at every sample rate.
  InvalidParamValue(Int32, NodeParam, Double)
  DuplicateValueBinding(Int32, String)
  InvalidValueRange(Int32, String)
  /// The binding's scale on a graph parameter is zero or not finite.
  InvalidScale(Int32)
  /// The binding targets a node that optimization eliminated.
  OrphanBinding(Int32, Int32)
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
/// Reusable, immutable audio patch blueprint pairing analyzed DSP topology
/// with validated control bindings.
pub struct Patch[K] {
  priv template : BoundTemplate[K]
}

///|
/// Number of nodes declared in this patch (including the implicit output node).
pub fn[K] Patch::length(self : Patch[K]) -> Int32 {
  self.template.graph().raw().length()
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
/// Authoring indices of the ADSR envelope nodes that survived optimization.
pub fn[K] Patch::adsr_nodes(self : Patch[K]) -> ReadOnlyArray[Int32] {
  self.template.graph().adsr_nodes()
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
  ForwardRef(target~ : Int32?)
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
priv enum PendingBinding[K] {
  NodeParam(K, Int32, NodeParam, ControlUnit, Double)
  NodeGate(K, Int32)
  HostValue(K, String, Double, Double, Double)
}

///|
/// Synchronous builder passed to `Patch::build` / `Patch::build_stereo`. Nodes
/// are wired by `Signal[K]` variable reference; control-rate parameters are
/// introduced via `b.param(...)`, typed gate sources via `b.gate(...)`, and
/// node parameter bindings via `.bind(...)`.
pub struct PatchBuilder[K] {
  priv nodes : Array[BuilderNodeSpec]
  priv mut materialized_count : Int32
  priv bindings : Array[PendingBinding[K]]
  priv mut error : PatchError?
}

///|
/// A mono (1-channel) signal reference inside `Patch::build` or
/// `Patch::build_stereo`. Supports `+` (mix), `*` (multiply),
/// `-` (invert / subtract), fluent mono processing methods, `pan` into a
/// `StereoSignal[K]`, and inline control bindings.
pub struct Signal[K] {
  priv builder : PatchBuilder[K]
  priv id : Int32?
}

///|
/// A stereo (2-channel) signal reference inside `Patch::build_stereo`.
/// Produced by `Signal::pan` and accepted by channel-preserving processors
/// (`gain`, `biquad`/`lowpass`/`highpass`/`bandpass`, `delay`, `clip`), or
/// summed back to mono via `mixdown`.
pub struct StereoSignal[K] {
  priv builder : PatchBuilder[K]
  priv id : Int32?
}

///|
/// A typed gate control source inside `Patch::build`. Pass to
/// `PatchBuilder::adsr(gate~, ...)` so only envelopes can be gated.
pub struct GateSignal[K] {
  priv builder : PatchBuilder[K]
  priv key : K
}

///|
/// Typed parameter binding passed directly to node constructors (e.g.
/// `gain(0.5, bind=ParamBind(Gain))` or
/// `lowpass(cutoff_hz=800.0, q=1.0, cutoff_bind=ParamBind(Lpf))`).
/// Because each node constructor only accepts bindings for parameters it owns,
/// invalid parameter-for-node and duplicate parameter bindings are
/// unrepresentable at compile time.
#derive(Debug, Eq)
pub struct ParamBind[K] {
  key : K
  unit : ControlUnit
  scale : Double
}

///|
pub extend ParamBind with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ParamBind with Eq::{not_equal, equal}

///|
/// Construct a typed parameter binding for `key` with optional unit conversion
/// and scale factor.
pub fn[K] ParamBind::ParamBind(
  key : K,
  unit~ : ControlUnit = Linear,
  scale~ : Double = 1.0,
) -> ParamBind[K] {
  { key, unit, scale, }
}

///|
fn[K] PatchBuilder::push_bind(
  self : PatchBuilder[K],
  id : Int32?,
  param : NodeParam,
  bind : ParamBind[K]?,
) -> Unit {
  if id is Some(node_id) && bind is Some(b) {
    self.bindings.push(NodeParam(b.key, node_id, param, b.unit, b.scale))
  }
}

///|
/// Number of materialized IR nodes added to this builder so far (excluding
/// unresolved/resolved `ForwardRef` placeholders).
pub fn[K] PatchBuilder::node_count(self : PatchBuilder[K]) -> Int32 {
  self.materialized_count
}

///|
fn[K] PatchBuilder::record_error(
  self : PatchBuilder[K],
  error : PatchError,
) -> Unit {
  if self.error is None {
    self.error = Some(error)
  }
}

///|
fn[K] PatchBuilder::fail_signal(
  self : PatchBuilder[K],
  error : PatchError,
) -> Signal[K] {
  self.record_error(error)
  { builder: self, id: None, }
}

///|
fn[K] PatchBuilder::fail_stereo_signal(
  self : PatchBuilder[K],
  error : PatchError,
) -> StereoSignal[K] {
  self.record_error(error)
  { builder: self, id: None, }
}

///|
fn[K] PatchBuilder::add_node(
  self : PatchBuilder[K],
  spec : BuilderNodeSpec,
) -> Signal[K] {
  let id = self.nodes.length()
  self.nodes.push(spec)
  self.materialized_count += 1
  { builder: self, id: Some(id), }
}

///|
fn[K] PatchBuilder::add_stereo_node(
  self : PatchBuilder[K],
  spec : BuilderNodeSpec,
) -> StereoSignal[K] {
  let id = self.nodes.length()
  self.nodes.push(spec)
  self.materialized_count += 1
  { builder: self, id: Some(id), }
}

///|
fn resolve_forward_target(
  nodes : Array[BuilderNodeSpec],
  start : Int32,
) -> Int32? {
  let mut cur : Int32? = Some(start)
  let mut steps = 0
  while cur is Some(idx) && steps <= nodes.length() {
    match nodes[idx] {
      ForwardRef(target~) => {
        cur = target
        steps += 1
      }
      _ => return Some(idx)
    }
  }
  None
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
  out_id : Int32?,
) -> Patch[K] raise PatchError {
  if builder.error is Some(err) {
    raise err
  }
  guard physical_equal(out_builder, builder) && out_id is Some(out_raw) else {
    raise CrossBuilderSignal
  }
  let count = builder.nodes.length()
  let dense = FixedArray::make(count, -1)
  let mut next_dense = 0
  for i in 0..<count {
    if !(builder.nodes[i] is ForwardRef(_)) {
      dense[i] = next_dense
      next_dense += 1
    }
  }
  for i in 0..<count {
    if builder.nodes[i] is ForwardRef(_) {
      guard resolve_forward_target(builder.nodes, i) is Some(target) else {
        raise CrossBuilderSignal
      }
      dense[i] = dense[target]
    }
  }
  let ir_nodes : Array[@model.DspNode[Int32]] = Array(capacity=next_dense + 1)
  for i in 0..<count {
    if builder.nodes[i] is ForwardRef(_) {
      continue
    }
    let ir_node = materialize_indexed_node(builder.nodes[i], dense)
    if @model.invalid_param(ir_node) is Some((param, value)) {
      raise InvalidParamValue(dense[i], param, value)
    }
    ir_nodes.push(ir_node)
  }
  ir_nodes.push(@model.DspNode::output(dense[out_raw]))
  let (raw_analyzed, positions) = @template.AnalyzedGraph::analyze(ir_nodes)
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
  let template = BoundTemplate::of(analyzed, indexed_bindings)
  { template, }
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
    materialized_count: 0,
    bindings: [],
    error: None,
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
    materialized_count: 0,
    bindings: [],
    error: None,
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
  if signal.id is Some(id) {
    self.bindings.push(NodeParam(key, id, Value, unit, scale))
  }
  signal
}

///|
/// Declare a typed gate control for `key`, to wire into `PatchBuilder::adsr`.
pub fn[K] PatchBuilder::gate(self : PatchBuilder[K], key : K) -> GateSignal[K] {
  { builder: self, key, }
}

///|
/// Build a feedback loop by passing a forward-referenced `Signal[K]` to `step`
/// and wiring `step`'s returned signal back into that reference.
pub fn[K] PatchBuilder::feedback(
  self : PatchBuilder[K],
  step : (Signal[K]) -> Signal[K],
) -> Signal[K] {
  let slot = self.nodes.length()
  self.nodes.push(ForwardRef(target=None))
  let out = step({ builder: self, id: Some(slot), })
  guard physical_equal(self, out.builder) && out.id is Some(out_id) else {
    return self.fail_signal(CrossBuilderSignal)
  }
  guard resolve_forward_target(self.nodes, out_id) is Some(resolved) else {
    return self.fail_signal(CrossBuilderSignal)
  }
  self.nodes[slot] = ForwardRef(target=Some(resolved))
  { builder: self, id: Some(resolved), }
}

///|
/// Oscillator driven by frequency `Signal[K]` (constant, control-rate, or
/// audio-rate) and optional phase modulation `Signal[K]`.
pub fn[K] PatchBuilder::oscillator(
  self : PatchBuilder[K],
  freq : Signal[K],
  waveform~ : Waveform,
  phase? : Signal[K],
) -> Signal[K] {
  guard physical_equal(self, freq.builder) && freq.id is Some(freq_id) else {
    return self.fail_signal(CrossBuilderSignal)
  }
  let phase_id : Int32? = match phase {
    None => None
    Some(p) =>
      match p.id {
        Some(pid) if physical_equal(self, p.builder) => Some(pid)
        _ => return self.fail_signal(CrossBuilderSignal)
      }
  }
  self.add_node(Oscillator(freq_id, waveform, phase_id))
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
  attack_bind? : ParamBind[K],
  decay_bind? : ParamBind[K],
  sustain_bind? : ParamBind[K],
  release_bind? : ParamBind[K],
) -> Signal[K] {
  let signal = self.add_node(Adsr(attack, decay, sustain, release))
  if gate is Some(g) {
    if !physical_equal(self, g.builder) {
      self.record_error(CrossBuilderSignal)
    } else if signal.id is Some(id) {
      self.bindings.push(NodeGate(g.key, id))
    }
  }
  self.push_bind(signal.id, Attack, attack_bind)
  self.push_bind(signal.id, Decay, decay_bind)
  self.push_bind(signal.id, Sustain, sustain_bind)
  self.push_bind(signal.id, Release, release_bind)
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
  number_bind? : ParamBind[K],
  pitch_bind? : ParamBind[K],
  speed_bind? : ParamBind[K],
  begin_bind? : ParamBind[K],
  end_bind? : ParamBind[K],
  loop_samples_bind? : ParamBind[K],
) -> Signal[K] {
  let signal = self.add_node(SamplePlayer(number, pitch, speed, begin, end))
  self.push_bind(signal.id, Sample, number_bind)
  self.push_bind(signal.id, Pitch, pitch_bind)
  self.push_bind(signal.id, Speed, speed_bind)
  self.push_bind(signal.id, Begin, begin_bind)
  self.push_bind(signal.id, End, end_bind)
  self.push_bind(signal.id, LoopSamples, loop_samples_bind)
  signal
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
  guard physical_equal(self.builder, other.builder) &&
    self.id is Some(a) &&
    other.id is Some(b) else {
    return self.builder.fail_signal(CrossBuilderSignal)
  }
  self.builder.add_node(Mix(a, b))
}

///|
/// Multiply two signals sample-wise (`a * b`), e.g. `osc * env`.
pub impl[K] Mul for Signal[K] with fn mul(self, other) {
  guard physical_equal(self.builder, other.builder) &&
    self.id is Some(a) &&
    other.id is Some(b) else {
    return self.builder.fail_signal(CrossBuilderSignal)
  }
  self.builder.add_node(Mul(a, b))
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
pub fn[K] Signal::gain(
  self : Signal[K],
  level : Double,
  bind? : ParamBind[K],
) -> Signal[K] {
  guard self.id is Some(id) else { return self }
  let out = self.builder.add_node(Gain(id, level))
  self.builder.push_bind(out.id, Gain, bind)
  out
}

///|
/// Shape this signal's amplitude with `envelope` at peak `level` (defaults to `1.0`).
pub fn[K] Signal::apply_envelope(
  self : Signal[K],
  envelope : Signal[K],
  level~ : Double = 1.0,
  bind? : ParamBind[K],
) -> Signal[K] {
  guard physical_equal(self.builder, envelope.builder) &&
    self.id is Some(a) &&
    envelope.id is Some(e) else {
    return self.builder.fail_signal(CrossBuilderSignal)
  }
  let out = self.builder.add_node(EnvelopeGain(a, e, level))
  self.builder.push_bind(out.id, Gain, bind)
  out
}

///|
/// Filter the signal through a biquad filter.
pub fn[K] Signal::biquad(
  self : Signal[K],
  mode~ : BiquadMode,
  cutoff_hz~ : Double,
  q~ : Double,
  cutoff_bind? : ParamBind[K],
  q_bind? : ParamBind[K],
) -> Signal[K] {
  guard self.id is Some(id) else { return self }
  let out = self.builder.add_node(Biquad(id, mode, cutoff_hz, q))
  self.builder.push_bind(out.id, Cutoff, cutoff_bind)
  self.builder.push_bind(out.id, Q, q_bind)
  out
}

///|
/// Low-pass biquad filter.
pub fn[K] Signal::lowpass(
  self : Signal[K],
  cutoff_hz~ : Double,
  q~ : Double,
  cutoff_bind? : ParamBind[K],
  q_bind? : ParamBind[K],
) -> Signal[K] {
  self.biquad(mode=LowPass, cutoff_hz~, q~, cutoff_bind?, q_bind?)
}

///|
/// High-pass biquad filter.
pub fn[K] Signal::highpass(
  self : Signal[K],
  cutoff_hz~ : Double,
  q~ : Double,
  cutoff_bind? : ParamBind[K],
  q_bind? : ParamBind[K],
) -> Signal[K] {
  self.biquad(mode=HighPass, cutoff_hz~, q~, cutoff_bind?, q_bind?)
}

///|
/// Band-pass biquad filter.
pub fn[K] Signal::bandpass(
  self : Signal[K],
  cutoff_hz~ : Double,
  q~ : Double,
  cutoff_bind? : ParamBind[K],
  q_bind? : ParamBind[K],
) -> Signal[K] {
  self.biquad(mode=BandPass, cutoff_hz~, q~, cutoff_bind?, q_bind?)
}

///|
/// Fixed delay line; times are in seconds.
pub fn[K] Signal::delay(
  self : Signal[K],
  max_delay~ : Double,
  delay? : Double,
  feedback? : Double,
  delay_bind? : ParamBind[K],
  feedback_bind? : ParamBind[K],
) -> Signal[K] {
  guard self.id is Some(id) else { return self }
  let out = self.builder.add_node(Delay(id, max_delay, delay, feedback))
  self.builder.push_bind(out.id, Feedback, feedback_bind)
  self.builder.push_bind(out.id, DelayTime, delay_bind)
  out
}

///|
/// Hard-clip the signal symmetrically at `±threshold`.
pub fn[K] Signal::clip(
  self : Signal[K],
  threshold : Double,
  bind? : ParamBind[K],
) -> Signal[K] {
  guard self.id is Some(id) else { return self }
  let out = self.builder.add_node(Clip(id, threshold))
  self.builder.push_bind(out.id, Threshold, bind)
  out
}

///|
/// Pan a mono signal to stereo (`-1.0` left, `0.0` center, `1.0` right).
pub fn[K] Signal::pan(
  self : Signal[K],
  position : Double,
  bind? : ParamBind[K],
) -> StereoSignal[K] {
  guard self.id is Some(id) else {
    return self.builder.fail_stereo_signal(CrossBuilderSignal)
  }
  let out = self.builder.add_stereo_node(Pan(id, position))
  self.builder.push_bind(out.id, Position, bind)
  out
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
  guard self.id is Some(_) else { return self }
  let span = from_max - from_min
  if span == 0.0 ||
    !span.is_finite() ||
    !from_min.is_finite() ||
    !from_max.is_finite() ||
    !to_min.is_finite() ||
    !to_max.is_finite() {
    return self.builder.fail_signal(InvalidRemapRange)
  }
  let scale = (to_max - to_min) / span
  let offset = to_min - from_min * scale
  self.gain(scale) + self.builder.constant(offset)
}

///|
/// Sum a stereo signal back to mono.
pub fn[K] StereoSignal::mixdown(self : StereoSignal[K]) -> Signal[K] {
  guard self.id is Some(id) else {
    return self.builder.fail_signal(CrossBuilderSignal)
  }
  self.builder.add_node(StereoMixdown(id))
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
  bind? : ParamBind[K],
) -> StereoSignal[K] {
  guard self.id is Some(id) else { return self }
  let out = self.builder.add_stereo_node(Gain(id, level))
  self.builder.push_bind(out.id, Gain, bind)
  out
}

///|
/// Filter both stereo channels through a matched biquad filter pair.
pub fn[K] StereoSignal::biquad(
  self : StereoSignal[K],
  mode~ : BiquadMode,
  cutoff_hz~ : Double,
  q~ : Double,
  cutoff_bind? : ParamBind[K],
  q_bind? : ParamBind[K],
) -> StereoSignal[K] {
  guard self.id is Some(id) else { return self }
  let out = self.builder.add_stereo_node(Biquad(id, mode, cutoff_hz, q))
  self.builder.push_bind(out.id, Cutoff, cutoff_bind)
  self.builder.push_bind(out.id, Q, q_bind)
  out
}

///|
/// Stereo low-pass biquad filter.
pub fn[K] StereoSignal::lowpass(
  self : StereoSignal[K],
  cutoff_hz~ : Double,
  q~ : Double,
  cutoff_bind? : ParamBind[K],
  q_bind? : ParamBind[K],
) -> StereoSignal[K] {
  self.biquad(mode=LowPass, cutoff_hz~, q~, cutoff_bind?, q_bind?)
}

///|
/// Stereo high-pass biquad filter.
pub fn[K] StereoSignal::highpass(
  self : StereoSignal[K],
  cutoff_hz~ : Double,
  q~ : Double,
  cutoff_bind? : ParamBind[K],
  q_bind? : ParamBind[K],
) -> StereoSignal[K] {
  self.biquad(mode=HighPass, cutoff_hz~, q~, cutoff_bind?, q_bind?)
}

///|
/// Stereo band-pass biquad filter.
pub fn[K] StereoSignal::bandpass(
  self : StereoSignal[K],
  cutoff_hz~ : Double,
  q~ : Double,
  cutoff_bind? : ParamBind[K],
  q_bind? : ParamBind[K],
) -> StereoSignal[K] {
  self.biquad(mode=BandPass, cutoff_hz~, q~, cutoff_bind?, q_bind?)
}

///|
/// Stereo fixed delay line; times are in seconds.
pub fn[K] StereoSignal::delay(
  self : StereoSignal[K],
  max_delay~ : Double,
  delay? : Double,
  feedback? : Double,
  delay_bind? : ParamBind[K],
  feedback_bind? : ParamBind[K],
) -> StereoSignal[K] {
  guard self.id is Some(id) else { return self }
  let out = self.builder.add_stereo_node(Delay(id, max_delay, delay, feedback))
  self.builder.push_bind(out.id, Feedback, feedback_bind)
  self.builder.push_bind(out.id, DelayTime, delay_bind)
  out
}

///|
/// Hard-clip both stereo channels symmetrically at `±threshold`.
pub fn[K] StereoSignal::clip(
  self : StereoSignal[K],
  threshold : Double,
  bind? : ParamBind[K],
) -> StereoSignal[K] {
  guard self.id is Some(id) else { return self }
  let out = self.builder.add_stereo_node(Clip(id, threshold))
  self.builder.push_bind(out.id, Threshold, bind)
  out
}
