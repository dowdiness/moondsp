///|
/// Unified authoring and control-binding error for `Patch`.
#derive(Debug, Eq)
pub(all) suberror PatchError {
  /// The node's parameter value lies outside its domain at every sample rate.
  InvalidParamValue(node~ : Int32, param~ : NodeParam, value~ : Double)
  /// The binding's scale on a graph parameter is zero or not finite.
  InvalidScale(binding~ : Int32)
  /// The binding targets a node that optimization eliminated.
  OrphanBinding(binding~ : Int32, node~ : Int32)
  /// A key was bound to both a gate and a numeric parameter/value target.
  MixedGateAndParamBinding(binding~ : Int32)
  /// A `BoundParam` created by `PatchBuilder::bind` was never attached to any node.
  UnusedBinding
  /// A `BoundParam` without `default` was passed to a parameter that has no neutral default (e.g. `cutoff_hz` or oscillator frequency).
  MissingDefault(argument~ : String)
  CrossBuilderSignal
  InvalidRemapRange
}

///|
pub impl Show for PatchError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend PatchError with Show::{to_string, output}

///|
/// Reusable, immutable audio patch blueprint pairing analyzed DSP topology
/// with validated control bindings.
struct Patch[K] {
  template : BoundTemplate[K]
}

///|
/// Two patches are equal if they have the same nodes with the same numbers, and the same
/// keys bound to the same of them. They then sound the same.
pub impl[K : Eq] Eq for Patch[K] with fn equal(self, other) {
  self.template.graph() == other.template.graph() &&
  self.template.bindings() == other.template.bindings()
}

///|
/// Number of nodes declared in this patch (including the implicit output node).
pub fn[K] Patch::length(self : Patch[K]) -> Int32 {
  self.template.graph().raw().length()
}

///|
/// Total delay-memory ceiling ("times ago") across a score's voices and effects,
/// in seconds of one ear or one voice: 64 MB at 48 kHz. The sounds that ring out can have as
/// much again, and so can the effects.
#internal(sound_bank)
pub const MAX_PAST : Double = 348.0

///|
/// How many seconds of the past it keeps while it plays: the longest times of all its
/// `Signal::ago`.
#internal(sound_bank)
pub fn[K] Patch::past(self : Patch[K]) -> Double {
  let mut seconds = 0.0
  for node in self.template.graph().raw().optimized_nodes() {
    if node is Ago(longest~, ..) {
      seconds += longest
    }
  }
  seconds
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
/// Inspect the validated control bindings of this patch.
pub fn[K] Patch::bindings(self : Patch[K]) -> BindingMap[K] {
  self.template.bindings()
}

///|
/// Whether a score can give the notes of `self` a shape, each part of it by itself:
/// `parts` are bound, and `hold` is that of a `Shape`.
pub fn[K : Eq] Patch::takes_shape(
  self : Patch[K],
  hold~ : K,
  parts~ : ArrayView[K],
) -> Bool {
  let bindings = self.bindings()
  let keys = bindings.keys()
  parts.all(part => keys.contains(part)) &&
  bindings.bindings(hold) is Some(targets) &&
  targets.any(each => each is Param(target, ..) && target.param() is Hold)
}

///|
/// The same patch with every bound key renamed by `rename`, which must keep
/// different keys different.
pub fn[K, L : Eq] Patch::rename_keys(
  self : Patch[K],
  rename : (K) -> L,
) -> Patch[L] {
  let { graph, bindings, } = self.template
  let keys = bindings.slots.keys.map(rename)
  for i, key in keys {
    for j in 0..<i {
      guard keys[j] != key else { abort("two keys renamed to one") }
    }
  }
  {
    template: {
      graph,
      bindings: {
        order: bindings.order,
        slots: { keys, rows: bindings.slots.rows, },
        defaults: bindings.defaults,
      },
    },
  }
}

///|
/// Authoring indices of the `adsr` and `decay` nodes that survived optimization.
pub fn[K] Patch::envelope_nodes(self : Patch[K]) -> ReadOnlyArray[Int32] {
  self.template.graph().envelope_nodes()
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
// PatchBuilder, Signal, SettingInput & SignalInput
// ---------------------------------------------------------------------------

///|
/// Unique heap-allocated identity token per `PatchBuilder` instance, used to
/// verify builder ownership across sealed trait objects without global state.
priv struct BuilderToken {
  mut _nonce : Int32
}

///|
priv struct StagedBind[K] {
  key : K
  default : Double?
  unit : ControlUnit
  scale : Double
  mut attached : Bool
}

///|
priv enum SettingKind {
  Fixed(Double)
  Bound(token~ : BuilderToken, slot~ : Int32)
}

///|
/// Opaque resolved setting payload returned by sealed `SettingInput` impls.
struct SettingSpec {
  kind : SettingKind
}

///|
/// Sealed trait for patch node parameter inputs: accepts either a literal
/// `Double` (fixed parameter) or a `BoundParam` created by `PatchBuilder::bind`.
pub trait SettingInput {
  fn to_setting_spec(Self) -> SettingSpec
}

///|
pub impl SettingInput for Double with fn to_setting_spec(self) {
  { kind: Fixed(self), }
}

///|
/// Opaque parameter binding handle created by `PatchBuilder::bind`. Pass to
/// any node parameter accepting `&SettingInput` or `&SignalInput`.
struct BoundParam {
  token : BuilderToken
  slot : Int32
}

///|
pub impl SettingInput for BoundParam with fn to_setting_spec(self) {
  { kind: Bound(token=self.token, slot=self.slot), }
}

///|
priv enum SignalKind {
  Number(Double)
  Bound(token~ : BuilderToken, slot~ : Int32)
  SignalRef(token~ : BuilderToken, id~ : Int32?)
}

///|
/// Opaque resolved payload returned by sealed `SignalInput` impls.
struct SignalSpec {
  kind : SignalKind
}

///|
/// Sealed trait for what can move at every sample, such as the frequency of an oscillator
/// or a filter in Hz, or a time in seconds: accepts a fixed number (`Double`), a
/// `BoundParam` from `PatchBuilder::bind`, or a dynamic `Signal[K]`.
pub trait SignalInput {
  fn to_signal_spec(Self) -> SignalSpec
}

///|
pub impl SignalInput for Double with fn to_signal_spec(self) {
  { kind: Number(self), }
}

///|
pub impl SignalInput for BoundParam with fn to_signal_spec(self) {
  { kind: Bound(token=self.token, slot=self.slot), }
}

///|
pub impl[K] SignalInput for Signal[K] with fn to_signal_spec(self) {
  { kind: SignalRef(token=self.builder.token, id=self.id), }
}

///|
priv enum BuilderNodeSpec {
  ForwardRef(target~ : Int32?)
  Constant(Double)
  Param(Double)
  Oscillator(Int32, Waveform, Int32?, Int32?)
  Noise(UInt32)
  ExternalInput(Channels)
  Adsr(Double, Double, Double, Double)
  SamplePlayer(Double, Double, Double, Double?, Double?, Double?, Int32?)
  Vibrato(Double, Double)
  Mix(Int32, Int32)
  Mul(Int32, Int32)
  Calculate(Int32, @dsp.Calculation, Int32)
  Gain(Int32, Double)
  EnvelopeGain(Int32, Int32, Double)
  Decay(Double)
  Shape(Double, Double, Double, Double, Double, Bool)
  Filter(Int32, FilterMode, Int32, Double)
  Delay(Int32, Double, Double?, Double?)
  Ago(Int32, Int32, Double)
  Clip(Int32, Double)
  Waveshape(Int32, @dsp.Curve, Int32)
  SampleHold(Int32, Int32)
  Pan(Int32, Double)
  StereoMixdown(Int32)
}

///|
priv enum PendingBinding[K] {
  NodeParam(K, Int32, NodeParam, ControlUnit, Double)
  NodeGate(K, Int32)
}

///|
/// Synchronous builder passed to `Patch::build` / `Patch::build_stereo`. Nodes
/// are wired by `Signal[K]` variable reference; control-rate parameters are
/// introduced via `p.param(...)`, typed gate sources via `p.gate(...)`, and
/// node parameter bindings via `p.bind(...)`.
struct PatchBuilder[K] {
  token : BuilderToken
  nodes : Array[BuilderNodeSpec]
  mut materialized_count : Int32
  staged_binds : Array[StagedBind[K]]
  bindings : Array[PendingBinding[K]]
  mut error : PatchError?
}

///|
/// A mono (1-channel) signal reference inside `Patch::build` or
/// `Patch::build_stereo`. Supports `+` (mix), `*` (multiply),
/// `-` (invert / subtract), fluent mono processing methods, and `pan` into a
/// `StereoSignal[K]`.
struct Signal[K] {
  builder : PatchBuilder[K]
  id : Int32?
}

///|
/// A stereo (2-channel) signal reference inside `Patch::build_stereo`.
/// Produced by `Signal::pan` and accepted by channel-preserving processors
/// (`gain`, `filter`/`lowpass`/`highpass`/`bandpass`, `delay`, `clip`), or
/// summed back to mono via `mixdown`.
struct StereoSignal[K] {
  builder : PatchBuilder[K]
  id : Int32?
}

///|
/// A typed gate control source inside `Patch::build`. Pass to
/// `PatchBuilder::adsr` or `PatchBuilder::decay`, so only envelopes can be gated.
struct GateSignal[K] {
  builder : PatchBuilder[K]
  key : K
}

///|
/// Declare a node parameter binding for `key`. Pass the returned `BoundParam`
/// to any node parameter accepting `&SettingInput`. When `default` is omitted,
/// the target node uses its documented per-parameter default.
pub fn[K] PatchBuilder::bind(
  self : PatchBuilder[K],
  key : K,
  default? : Double,
  unit~ : ControlUnit = Linear,
  scale~ : Double = 1.0,
) -> BoundParam {
  let slot = self.staged_binds.length()
  self.staged_binds.push({ key, default, unit, scale, attached: false, })
  { token: self.token, slot, }
}

///|
fn[K] PatchBuilder::resolve_bound_param(
  self : PatchBuilder[K],
  token : BuilderToken,
  slot : Int32,
) -> StagedBind[K]? {
  guard physical_equal(self.token, token) &&
    slot >= 0 &&
    slot < self.staged_binds.length() else {
    self.record_error(CrossBuilderSignal)
    return None
  }
  let staged = self.staged_binds[slot]
  staged.attached = true
  Some(staged)
}

///|
fn[K] PatchBuilder::resolve_setting(
  self : PatchBuilder[K],
  input : &SettingInput,
  fallback_default : Double,
) -> (Double, StagedBind[K]?) {
  match input.to_setting_spec().kind {
    Fixed(value) => (value, None)
    Bound(token~, slot~) =>
      match self.resolve_bound_param(token, slot) {
        None => (fallback_default, None)
        Some(staged) =>
          (staged.default.unwrap_or(fallback_default), Some(staged))
      }
  }
}

///|
fn[K] PatchBuilder::resolve_required_setting(
  self : PatchBuilder[K],
  input : &SettingInput,
  argument~ : String,
) -> (Double, StagedBind[K]?) {
  match input.to_setting_spec().kind {
    Fixed(value) => (value, None)
    Bound(token~, slot~) =>
      match self.resolve_bound_param(token, slot) {
        None => (0.0, None)
        Some(staged) =>
          match staged.default {
            Some(v) => (v, Some(staged))
            None => {
              self.record_error(MissingDefault(argument~))
              (0.0, None)
            }
          }
      }
  }
}

///|
fn[K] PatchBuilder::resolve_optional_setting(
  self : PatchBuilder[K],
  input : &SettingInput?,
  fallback_default : Double,
) -> (Double?, StagedBind[K]?) {
  match input {
    None => (None, None)
    Some(setting) => {
      let (value, staged) = self.resolve_setting(setting, fallback_default)
      (Some(value), staged)
    }
  }
}

///|
fn[K] PatchBuilder::attach_bind(
  self : PatchBuilder[K],
  id : Int32?,
  param : NodeParam,
  staged : StagedBind[K]?,
) -> Unit {
  if id is Some(node_id) && staged is Some(b) {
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
    Oscillator(freq_id, waveform, phase_id, pitch_mod_id) =>
      @model.DspNode::oscillator(
        dense[freq_id],
        waveform,
        phase?=phase_id.map(id => dense[id]),
        pitch_mod?=pitch_mod_id.map(id => dense[id]),
      )
    Noise(seed) => @model.DspNode::noise(seed)
    ExternalInput(channels) => @model.DspNode::external_input(channels~)
    Adsr(attack, decay, sustain, release) =>
      @model.DspNode::adsr(attack~, decay~, sustain~, release~)
    SamplePlayer(number, pitch, speed, begin, end, loop_samples, pitch_mod) =>
      @model.DspNode::sample_player(
        number~,
        pitch~,
        speed~,
        begin?,
        end?,
        loop_samples?,
        pitch_mod?=pitch_mod.map(id => dense[id]),
      )
    Vibrato(rate, depth) => @model.DspNode::vibrato(rate~, depth~)
    Mix(a, b) => @model.DspNode::mix(dense[a], dense[b])
    Mul(a, b) => @model.DspNode::mul(dense[a], dense[b])
    Calculate(a, calculation, b) =>
      @model.DspNode::calculate(dense[a], calculation, dense[b])
    Gain(input, level) => @model.DspNode::gain(dense[input], level)
    EnvelopeGain(input, env, level) =>
      @model.DspNode::envelope_gain(
        input=dense[input],
        envelope=dense[env],
        level~,
      )
    Decay(time) => @model.DspNode::decay(time~)
    Shape(attack, hold, decay, sustain, release, ends_with_note) =>
      @model.DspNode::shape(
        attack~,
        hold~,
        decay~,
        sustain~,
        release~,
        ends_with_note~,
      )
    Filter(input, mode, cutoff, q) =>
      @model.DspNode::filter(
        input=dense[input],
        mode~,
        cutoff=dense[cutoff],
        q~,
      )
    Delay(input, max_delay, delay, feedback) =>
      @model.DspNode::delay(input=dense[input], max_delay~, delay?, feedback?)
    Ago(input, time, longest) =>
      @model.DspNode::ago(input=dense[input], time=dense[time], longest~)
    Clip(input, threshold) => @model.DspNode::clip(dense[input], threshold)
    Waveshape(input, curve, amount) =>
      @model.DspNode::waveshape(dense[input], curve, dense[amount])
    SampleHold(input, rate) =>
      @model.DspNode::sample_hold(dense[input], dense[rate])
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
      raise InvalidParamValue(node=dense[i], param~, value~)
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
    }
  }
  let template = BoundTemplate::of(analyzed, indexed_bindings)
  for staged in builder.staged_binds {
    if !staged.attached {
      raise UnusedBinding
    }
  }
  { template, }
}

///|
fn[K] PatchBuilder::PatchBuilder() -> PatchBuilder[K] {
  {
    token: { _nonce: 0, },
    nodes: [],
    materialized_count: 0,
    staged_binds: [],
    bindings: [],
    error: None,
  }
}

///|
/// Build a mono `Patch[K]` by wiring `Signal[K]` values in a synchronous
/// callback. The returned `Signal[K]` is automatically connected to the patch
/// output.
pub fn[K : Eq] Patch::build(
  f : (PatchBuilder[K]) -> Signal[K],
) -> Patch[K] raise PatchError {
  let builder : PatchBuilder[K] = PatchBuilder()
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
  let builder : PatchBuilder[K] = PatchBuilder()
  let out_signal = f(builder)
  finalize_builder_patch(builder, out_signal.builder, out_signal.id)
}

///|
/// Build a mono `Patch[K]` from a closure that may raise `E`, mapping any
/// graph `PatchError` into `E` via `map_error`.
#internal(instrument_controls)
pub fn[K : Eq, E : Error] Patch::build_with(
  f : (PatchBuilder[K]) -> Signal[K] raise E,
  map_error~ : (PatchError) -> E,
) -> Patch[K] raise E {
  let builder : PatchBuilder[K] = PatchBuilder()
  let out_signal = f(builder)
  finalize_builder_patch(builder, out_signal.builder, out_signal.id) catch {
    err => raise map_error(err)
  }
}

///|
/// Build a stereo `Patch[K]` from a closure that may raise `E`, mapping any
/// graph `PatchError` into `E` via `map_error`.
#internal(instrument_controls)
pub fn[K : Eq, E : Error] Patch::build_stereo_with(
  f : (PatchBuilder[K]) -> StereoSignal[K] raise E,
  map_error~ : (PatchError) -> E,
) -> Patch[K] raise E {
  let builder : PatchBuilder[K] = PatchBuilder()
  let out_signal = f(builder)
  finalize_builder_patch(builder, out_signal.builder, out_signal.id) catch {
    err => raise map_error(err)
  }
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
/// Declare a typed gate control for `key`, to wire into `PatchBuilder::adsr`
/// or `PatchBuilder::decay`.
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
/// The node that gives `input`: a number is a constant one and a bound
/// parameter one that its key sets. `None` once the patch has failed.
fn[K] PatchBuilder::moving_input(
  self : PatchBuilder[K],
  input : &SignalInput,
  argument~ : String,
) -> Int32? {
  match input.to_signal_spec().kind {
    Number(number) => self.constant(number).id
    Bound(token~, slot~) => {
      guard self.resolve_bound_param(token, slot) is Some(staged) else {
        return None
      }
      guard staged.default is Some(default) else {
        return self.fail_signal(MissingDefault(argument~)).id
      }
      self.param(staged.key, default~, unit=staged.unit, scale=staged.scale).id
    }
    SignalRef(token~, id~) =>
      if physical_equal(self.token, token) {
        id
      } else {
        self.fail_signal(CrossBuilderSignal).id
      }
  }
}

///|
/// Oscillator driven by frequency `&SignalInput` (fixed Hz `Double` or dynamic
/// `Signal[K]`) and optional phase modulation `Signal[K]`.
pub fn[K] PatchBuilder::oscillator(
  self : PatchBuilder[K],
  freq : &SignalInput,
  waveform~ : Waveform,
  phase? : Signal[K],
  pitch_mod? : Signal[K],
) -> Signal[K] {
  guard self.moving_input(freq, argument="freq") is Some(freq_id) else {
    return { builder: self, id: None, }
  }
  let phase_id : Int32? = match phase {
    None => None
    Some(p) =>
      match p.id {
        Some(pid) if physical_equal(self, p.builder) => Some(pid)
        _ => return self.fail_signal(CrossBuilderSignal)
      }
  }
  let pitch_mod_id : Int32? = match pitch_mod {
    None => None
    Some(m) =>
      match m.id {
        Some(mid) if physical_equal(self, m.builder) => Some(mid)
        _ => return self.fail_signal(CrossBuilderSignal)
      }
  }
  self.add_node(Oscillator(freq_id, waveform, phase_id, pitch_mod_id))
}

///|
/// Sine oscillator driven by frequency `&SignalInput` (fixed Hz or `Signal[K]`).
pub fn[K] PatchBuilder::sine(
  self : PatchBuilder[K],
  freq : &SignalInput,
  phase? : Signal[K],
  pitch_mod? : Signal[K],
) -> Signal[K] {
  self.oscillator(freq, waveform=Sine, phase?, pitch_mod?)
}

///|
/// Sawtooth oscillator driven by frequency `&SignalInput` (fixed Hz or `Signal[K]`).
pub fn[K] PatchBuilder::saw(
  self : PatchBuilder[K],
  freq : &SignalInput,
  phase? : Signal[K],
  pitch_mod? : Signal[K],
) -> Signal[K] {
  self.oscillator(freq, waveform=Saw, phase?, pitch_mod?)
}

///|
/// Square oscillator driven by frequency `&SignalInput` (fixed Hz or `Signal[K]`).
pub fn[K] PatchBuilder::square(
  self : PatchBuilder[K],
  freq : &SignalInput,
  phase? : Signal[K],
  pitch_mod? : Signal[K],
) -> Signal[K] {
  self.oscillator(freq, waveform=Square, phase?, pitch_mod?)
}

///|
/// Triangle oscillator driven by frequency `&SignalInput` (fixed Hz or `Signal[K]`).
pub fn[K] PatchBuilder::triangle(
  self : PatchBuilder[K],
  freq : &SignalInput,
  phase? : Signal[K],
  pitch_mod? : Signal[K],
) -> Signal[K] {
  self.oscillator(freq, waveform=Triangle, phase?, pitch_mod?)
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
/// External mono audio input fed via `PatchRuntime::feed`.
pub fn[K] PatchBuilder::input(self : PatchBuilder[K]) -> Signal[K] {
  self.add_node(ExternalInput(Mono))
}

///|
/// External stereo audio input fed via `PatchRuntime::feed`.
pub fn[K] PatchBuilder::stereo_input(self : PatchBuilder[K]) -> StereoSignal[K] {
  let id = self.add_node(ExternalInput(Stereo)).id
  { builder: self, id, }
}

///|
/// ADSR envelope generator; times are in seconds and sustain is in `0.0..1.0`.
/// Pass `gate` from `PatchBuilder::gate(key)` to bind its gate directly.
/// Omitted or unbound defaults: `attack=0.0`, `decay=0.0`, `sustain=1.0`,
/// `release=0.0`.
pub fn[K] PatchBuilder::adsr(
  self : PatchBuilder[K],
  gate? : GateSignal[K],
  attack~ : &SettingInput = 0.0,
  decay~ : &SettingInput = 0.0,
  sustain~ : &SettingInput = 1.0,
  release~ : &SettingInput = 0.0,
) -> Signal[K] {
  let (attack_v, attack_b) = self.resolve_setting(attack, 0.0)
  let (decay_v, decay_b) = self.resolve_setting(decay, 0.0)
  let (sustain_v, sustain_b) = self.resolve_setting(sustain, 1.0)
  let (release_v, release_b) = self.resolve_setting(release, 0.0)
  let signal = self.add_node(Adsr(attack_v, decay_v, sustain_v, release_v))
  if gate is Some(g) {
    self.attach_gate(signal.id, g)
  }
  self.attach_bind(signal.id, Attack, attack_b)
  self.attach_bind(signal.id, Decay, decay_b)
  self.attach_bind(signal.id, Sustain, sustain_b)
  self.attach_bind(signal.id, Release, release_b)
  signal
}

///|
/// A level that starts at 1 when `gate` opens and falls 60 dB in `time`
/// seconds, then is 0. Unlike `adsr`, it goes on when the gate closes, so a
/// short note does not cut it off.
pub fn[K] PatchBuilder::decay(
  self : PatchBuilder[K],
  gate? : GateSignal[K],
  time~ : &SettingInput,
) -> Signal[K] {
  let (time_v, time_b) = self.resolve_required_setting(time, argument="time")
  let signal = self.add_node(Decay(time_v))
  if gate is Some(gate) {
    self.attach_gate(signal.id, gate)
  }
  self.attach_bind(signal.id, Decay, time_b)
  signal
}

///|
/// How a value moves within a note, as `@dsp.Shape`: it rises to 1 in `attack`,
/// stays for `hold`, falls 60 dB in `decay` on its way to `sustain`, and goes to
/// 0 in `release` when `gate` closes. Times are in seconds. A part of `FOREVER`
/// is one that the shape does not have.
///
/// Without `decay` it rises to `sustain`, or 1, and stays, and `hold` then says how
/// long the note is. Without `release` the gate closing changes nothing, unless the
/// shape `ends_with_note`: then a level that would stay is let go in 5 ms.
pub fn[K] PatchBuilder::shape(
  self : PatchBuilder[K],
  gate? : GateSignal[K],
  attack~ : &SettingInput = 0.0,
  hold~ : &SettingInput = @dsp.FOREVER,
  decay~ : &SettingInput = @dsp.FOREVER,
  sustain? : &SettingInput,
  release~ : &SettingInput = @dsp.FOREVER,
  ends_with_note~ : Bool = false,
) -> Signal[K] {
  let (attack, attack_b) = self.resolve_setting(attack, 0.0)
  let (decay, decay_b) = self.resolve_setting(decay, @dsp.FOREVER)
  let (hold, hold_b) = self.resolve_setting(hold, @dsp.FOREVER)
  let end = if decay < @dsp.FOREVER { 0.0 } else { 1.0 }
  let (sustain, sustain_b) = match sustain {
    Some(sustain) => self.resolve_setting(sustain, end)
    None => (end, None)
  }
  let (release, release_b) = self.resolve_setting(release, @dsp.FOREVER)
  let signal = self.add_node(
    Shape(attack, hold, decay, sustain, release, ends_with_note),
  )
  if gate is Some(gate) {
    self.attach_gate(signal.id, gate)
  }
  self.attach_bind(signal.id, Attack, attack_b)
  self.attach_bind(signal.id, Hold, hold_b)
  self.attach_bind(signal.id, Decay, decay_b)
  self.attach_bind(signal.id, Sustain, sustain_b)
  self.attach_bind(signal.id, Release, release_b)
  signal
}

///|
fn[K] PatchBuilder::attach_gate(
  self : PatchBuilder[K],
  id : Int32?,
  gate : GateSignal[K],
) -> Unit {
  if !physical_equal(self, gate.builder) {
    self.record_error(CrossBuilderSignal)
  } else if id is Some(id) {
    self.bindings.push(NodeGate(gate.key, id))
  }
}

///|
/// Preserve both lanes with one cursor. Use `mixdown()` for a mono signal.
/// Omitted or unbound defaults: `number=0.0`, `pitch=60.0`, `speed=1.0`,
/// `begin=0.0`, `end=1.0`, `loop_samples=0.0`.
pub fn[K] PatchBuilder::sample_player(
  self : PatchBuilder[K],
  number~ : &SettingInput = 0.0,
  pitch~ : &SettingInput = 60.0,
  speed~ : &SettingInput = 1.0,
  begin? : &SettingInput,
  end? : &SettingInput,
  loop_samples? : &SettingInput,
  pitch_mod? : Signal[K],
) -> StereoSignal[K] {
  let (number_v, number_b) = self.resolve_setting(number, 0.0)
  let (pitch_v, pitch_b) = self.resolve_setting(pitch, 60.0)
  let (speed_v, speed_b) = self.resolve_setting(speed, 1.0)
  let (begin_v, begin_b) = self.resolve_optional_setting(begin, 0.0)
  let (end_v, end_b) = self.resolve_optional_setting(end, 1.0)
  let (loop_v, loop_b) = self.resolve_optional_setting(loop_samples, 0.0)
  let mod_id = match pitch_mod {
    None => None
    Some(sig) => {
      guard physical_equal(self, sig.builder) && sig.id is Some(id) else {
        return self.fail_stereo_signal(CrossBuilderSignal)
      }
      Some(id)
    }
  }
  let signal = self.add_stereo_node(
    SamplePlayer(number_v, pitch_v, speed_v, begin_v, end_v, loop_v, mod_id),
  )
  self.attach_bind(signal.id, Sample, number_b)
  self.attach_bind(signal.id, Pitch, pitch_b)
  self.attach_bind(signal.id, Speed, speed_b)
  self.attach_bind(signal.id, Begin, begin_b)
  self.attach_bind(signal.id, End, end_b)
  self.attach_bind(signal.id, LoopSamples, loop_b)
  signal
}

///|
/// Pitch-ratio vibrato LFO (`2^(depth * sin(phase) / 12)`), wired into
/// `oscillator(..., pitch_mod=...)` or `sample_player(..., pitch_mod=...)`.
pub fn[K] PatchBuilder::vibrato(
  self : PatchBuilder[K],
  rate~ : &SettingInput = @dsp.DEFAULT_VIBRATO_RATE,
  depth~ : &SettingInput = 0.0,
) -> Signal[K] {
  let (rate_v, rate_b) = self.resolve_setting(rate, @dsp.DEFAULT_VIBRATO_RATE)
  let (depth_v, depth_b) = self.resolve_setting(depth, 0.0)
  let signal = self.add_node(Vibrato(rate_v, depth_v))
  self.attach_bind(signal.id, VibratoRate, rate_b)
  self.attach_bind(signal.id, VibratoDepth, depth_b)
  signal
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
fn[K] Signal::calculate(
  self : Signal[K],
  calculation : @dsp.Calculation,
  other : Signal[K],
) -> Signal[K] {
  guard physical_equal(self.builder, other.builder) &&
    self.id is Some(a) &&
    other.id is Some(b) else {
    return self.builder.fail_signal(CrossBuilderSignal)
  }
  self.builder.add_node(Calculate(a, calculation, b))
}

///|
/// Divide by a signal at each sample. A divisor nearer to 0 than `@dsp.LEAST_DIVISOR` counts
/// as that far from it, so nothing gets more than 1000 times as loud.
pub impl[K] Div for Signal[K] with fn div(self, other) {
  self.calculate(Divide, other)
}

///|
/// The larger of the two at each sample. `signal.max(-signal)` is how far it is from 0.
pub fn[K] Signal::max(self : Signal[K], other : Signal[K]) -> Signal[K] {
  self.calculate(Max, other)
}

///|
/// The smaller of the two at each sample.
pub fn[K] Signal::min(self : Signal[K], other : Signal[K]) -> Signal[K] {
  self.calculate(Min, other)
}

///|
/// Invert signal polarity (`-signal`).
pub impl[K] Neg for Signal[K] with fn neg(self) {
  self.gain(-1.0)
}

///|
/// Subtract two signals (`a - b`).
pub impl[K] Sub for Signal[K] with fn sub(self, other) {
  guard physical_equal(self.builder, other.builder) &&
    self.id is Some(_) &&
    other.id is Some(_) else {
    return self.builder.fail_signal(CrossBuilderSignal)
  }
  self + -other
}

///|
/// Scale signal amplitude by `level` (default `1.0` when bound without default).
pub fn[K] Signal::gain(self : Signal[K], level : &SettingInput) -> Signal[K] {
  guard self.id is Some(id) else { return self }
  let (level_v, level_b) = self.builder.resolve_setting(level, 1.0)
  let out = self.builder.add_node(Gain(id, level_v))
  self.builder.attach_bind(out.id, Gain, level_b)
  out
}

///|
/// Shape this signal's amplitude with `envelope` at peak `level` (defaults to
/// `1.0`).
pub fn[K] Signal::shaped_by(
  self : Signal[K],
  envelope : Signal[K],
  level~ : &SettingInput = 1.0,
) -> Signal[K] {
  let id = self.builder.envelope_gain(self.id, envelope, level)
  { builder: self.builder, id, }
}

///|
fn[K] PatchBuilder::envelope_gain(
  self : PatchBuilder[K],
  input : Int32?,
  envelope : Signal[K],
  level : &SettingInput,
) -> Int32? {
  guard physical_equal(self, envelope.builder) &&
    input is Some(a) &&
    envelope.id is Some(e) else {
    self.record_error(CrossBuilderSignal)
    return None
  }
  let (level_v, level_b) = self.resolve_setting(level, 1.0)
  let out = self.add_node(EnvelopeGain(a, e, level_v))
  self.attach_bind(out.id, Gain, level_b)
  out.id
}

///|
/// Shape both channels with one envelope.
pub fn[K] StereoSignal::shaped_by(
  self : StereoSignal[K],
  envelope : Signal[K],
  level~ : &SettingInput = 1.0,
) -> StereoSignal[K] {
  let id = self.builder.envelope_gain(self.id, envelope, level)
  { builder: self.builder, id, }
}

///|
/// The filter of `input`, mono or stereo as `input` is.
fn[K] PatchBuilder::filter(
  self : PatchBuilder[K],
  input : Int32,
  mode : FilterMode,
  cutoff_hz : &SignalInput,
  q : &SettingInput,
) -> Int32? {
  guard self.moving_input(cutoff_hz, argument="cutoff_hz") is Some(cutoff) else {
    return None
  }
  let (q_v, q_b) = self.resolve_setting(q, 0.707)
  let out = self.add_node(Filter(input, mode, cutoff, q_v))
  self.attach_bind(out.id, Q, q_b)
  out.id
}

///|
/// Filter the signal.
/// `cutoff_hz` takes a value, a `BoundParam` with a `default`, or a signal that
/// moves it every sample; `q` defaults to `0.707`.
pub fn[K] Signal::filter(
  self : Signal[K],
  mode~ : FilterMode,
  cutoff_hz~ : &SignalInput,
  q~ : &SettingInput = 0.707,
) -> Signal[K] {
  guard self.id is Some(id) else { return self }
  { builder: self.builder, id: self.builder.filter(id, mode, cutoff_hz, q), }
}

///|
/// Low-pass filter (`q` defaults to `0.707`).
pub fn[K] Signal::lowpass(
  self : Signal[K],
  cutoff_hz~ : &SignalInput,
  q~ : &SettingInput = 0.707,
) -> Signal[K] {
  self.filter(mode=LowPass, cutoff_hz~, q~)
}

///|
/// High-pass filter (`q` defaults to `0.707`).
pub fn[K] Signal::highpass(
  self : Signal[K],
  cutoff_hz~ : &SignalInput,
  q~ : &SettingInput = 0.707,
) -> Signal[K] {
  self.filter(mode=HighPass, cutoff_hz~, q~)
}

///|
/// Band-pass filter (`q` defaults to `0.707`).
pub fn[K] Signal::bandpass(
  self : Signal[K],
  cutoff_hz~ : &SignalInput,
  q~ : &SettingInput = 0.707,
) -> Signal[K] {
  self.filter(mode=BandPass, cutoff_hz~, q~)
}

///|
/// Fixed delay line; times are in seconds.
/// Unbound defaults: `delay_s=max_delay_s`, `feedback=0.0`.
pub fn[K] Signal::delay(
  self : Signal[K],
  max_delay_s~ : Double,
  delay_s? : &SettingInput,
  feedback? : &SettingInput,
) -> Signal[K] {
  guard self.id is Some(id) else { return self }
  let (delay_v, delay_b) = self.builder.resolve_optional_setting(
    delay_s, max_delay_s,
  )
  let (feedback_v, feedback_b) = self.builder.resolve_optional_setting(
    feedback, 0.0,
  )
  let out = self.builder.add_node(Delay(id, max_delay_s, delay_v, feedback_v))
  self.builder.attach_bind(out.id, Feedback, feedback_b)
  self.builder.attach_bind(out.id, DelayTime, delay_b)
  out
}

///|
/// What the signal was `seconds` ago, from 0 to `longest_s`. The time can move at every
/// sample, which bends the pitch, or jump, which fades to the new place in 10 ms.
///
/// In a `PatchBuilder::feedback` this makes an echo or a string. There the time is
/// exact too, and at least one sample. A loop that could get louder at each turn is kept at
/// full scale, and fades out after the note. One that gets weaker by itself is never
/// turned down. Which it is follows from the graph; a value that a host can set counts as
/// any value.
pub fn[K] Signal::ago(
  self : Signal[K],
  seconds : &SignalInput,
  longest_s~ : Double,
) -> Signal[K] {
  guard self.id is Some(id) else { return self }
  guard self.builder.moving_input(seconds, argument="seconds") is Some(time) else {
    return { ..self, id: None, }
  }
  self.builder.add_node(Ago(id, time, longest_s))
}

///|
/// Hard-clip the signal symmetrically at `±threshold` (default `1.0` when bound
/// without default).
pub fn[K] Signal::clip(
  self : Signal[K],
  threshold : &SettingInput,
) -> Signal[K] {
  guard self.id is Some(id) else { return self }
  let (threshold_v, threshold_b) = self.builder.resolve_setting(threshold, 1.0)
  let out = self.builder.add_node(Clip(id, threshold_v))
  self.builder.attach_bind(out.id, Threshold, threshold_b)
  out
}

///|
fn[K] Signal::waveshape(
  self : Signal[K],
  curve : @dsp.Curve,
  amount : &SignalInput,
) -> Signal[K] {
  guard self.id is Some(id) else { return self }
  guard self.builder.moving_input(amount, argument="amount") is Some(amount) else {
    return { ..self, id: None, }
  }
  self.builder.add_node(Waveshape(id, curve, amount))
}

///|
/// Round what is loud, which adds overtones. Full scale stays full scale, and what is quiet
/// gets louder, by up to `sqrt(1 + amount²)`.
///
/// The amount goes from 0 to 100 and can move at every sample. As with `Signal::fold`,
/// the wave comes out half a sample later, and an amount of 0 still takes 2 dB at 10 kHz.
pub fn[K] Signal::warm(self : Signal[K], amount : &SignalInput) -> Signal[K] {
  self.waveshape(Warm, amount)
}

///|
/// Turn back what is loud, again and again: with the amount 1 full scale is at the top, with
/// 2 it is back at 0, with 3 at -1, and so on. The amount goes from 0 to 100 and can
/// move at every sample.
pub fn[K] Signal::fold(self : Signal[K], amount : &SignalInput) -> Signal[K] {
  self.waveshape(Fold, amount)
}

///|
/// Round to the nearest of `2^(bits - 1)` steps between 0 and 1, as a converter of so many
/// bits does. The bits go from 1 to 24, need not be whole, and can move at every sample.
pub fn[K] Signal::crush(self : Signal[K], bits : &SignalInput) -> Signal[K] {
  self.waveshape(Crush, bits)
}

///|
/// Take the signal `hertz` times a second and hold each value, as an old sampler does. The
/// rate goes from 0.1 Hz to the sample rate and can move at every sample.
pub fn[K] Signal::rate(self : Signal[K], hertz : &SignalInput) -> Signal[K] {
  guard self.id is Some(id) else { return self }
  guard self.builder.moving_input(hertz, argument="hertz") is Some(rate) else {
    return { ..self, id: None, }
  }
  self.builder.add_node(SampleHold(id, rate))
}

///|
/// Pan a mono signal to stereo (`-1.0` left, `0.0` center, `1.0` right;
/// defaults to `0.0` when bound without default).
pub fn[K] Signal::pan(
  self : Signal[K],
  position : &SettingInput,
) -> StereoSignal[K] {
  guard self.id is Some(id) else {
    return self.builder.fail_stereo_signal(CrossBuilderSignal)
  }
  let (position_v, position_b) = self.builder.resolve_setting(position, 0.0)
  let out = self.builder.add_stereo_node(Pan(id, position_v))
  self.builder.attach_bind(out.id, Position, position_b)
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
/// Mix two stereo signals channel-wise (`a + b`).
pub impl[K] Add for StereoSignal[K] with fn add(self, other) {
  guard physical_equal(self.builder, other.builder) &&
    self.id is Some(a) &&
    other.id is Some(b) else {
    return self.builder.fail_stereo_signal(CrossBuilderSignal)
  }
  self.builder.add_stereo_node(Mix(a, b))
}

///|
/// Invert stereo signal polarity (`-stereo`).
pub impl[K] Neg for StereoSignal[K] with fn neg(self) {
  self.gain(-1.0)
}

///|
/// Subtract two stereo signals channel-wise (`a - b`).
pub impl[K] Sub for StereoSignal[K] with fn sub(self, other) {
  guard physical_equal(self.builder, other.builder) &&
    self.id is Some(_) &&
    other.id is Some(_) else {
    return self.builder.fail_stereo_signal(CrossBuilderSignal)
  }
  self + -other
}

///|
/// Scale both stereo channels by `level` (default `1.0` when bound without
/// default).
pub fn[K] StereoSignal::gain(
  self : StereoSignal[K],
  level : &SettingInput,
) -> StereoSignal[K] {
  guard self.id is Some(id) else { return self }
  let (level_v, level_b) = self.builder.resolve_setting(level, 1.0)
  let out = self.builder.add_stereo_node(Gain(id, level_v))
  self.builder.attach_bind(out.id, Gain, level_b)
  out
}

///|
/// Filter both stereo channels alike.
/// `cutoff_hz` takes a value, a `BoundParam` with a `default`, or a signal that
/// moves it every sample; `q` defaults to `0.707`.
pub fn[K] StereoSignal::filter(
  self : StereoSignal[K],
  mode~ : FilterMode,
  cutoff_hz~ : &SignalInput,
  q~ : &SettingInput = 0.707,
) -> StereoSignal[K] {
  guard self.id is Some(id) else { return self }
  { builder: self.builder, id: self.builder.filter(id, mode, cutoff_hz, q), }
}

///|
/// Stereo low-pass filter (`q` defaults to `0.707`).
pub fn[K] StereoSignal::lowpass(
  self : StereoSignal[K],
  cutoff_hz~ : &SignalInput,
  q~ : &SettingInput = 0.707,
) -> StereoSignal[K] {
  self.filter(mode=LowPass, cutoff_hz~, q~)
}

///|
/// Stereo high-pass filter (`q` defaults to `0.707`).
pub fn[K] StereoSignal::highpass(
  self : StereoSignal[K],
  cutoff_hz~ : &SignalInput,
  q~ : &SettingInput = 0.707,
) -> StereoSignal[K] {
  self.filter(mode=HighPass, cutoff_hz~, q~)
}

///|
/// Stereo band-pass filter (`q` defaults to `0.707`).
pub fn[K] StereoSignal::bandpass(
  self : StereoSignal[K],
  cutoff_hz~ : &SignalInput,
  q~ : &SettingInput = 0.707,
) -> StereoSignal[K] {
  self.filter(mode=BandPass, cutoff_hz~, q~)
}

///|
/// Stereo fixed delay line; times are in seconds.
/// Unbound defaults: `delay_s=max_delay_s`, `feedback=0.0`.
pub fn[K] StereoSignal::delay(
  self : StereoSignal[K],
  max_delay_s~ : Double,
  delay_s? : &SettingInput,
  feedback? : &SettingInput,
) -> StereoSignal[K] {
  guard self.id is Some(id) else { return self }
  let (delay_v, delay_b) = self.builder.resolve_optional_setting(
    delay_s, max_delay_s,
  )
  let (feedback_v, feedback_b) = self.builder.resolve_optional_setting(
    feedback, 0.0,
  )
  let out = self.builder.add_stereo_node(
    Delay(id, max_delay_s, delay_v, feedback_v),
  )
  self.builder.attach_bind(out.id, Feedback, feedback_b)
  self.builder.attach_bind(out.id, DelayTime, delay_b)
  out
}

///|
/// Hard-clip both stereo channels symmetrically at `±threshold` (default `1.0`
/// when bound without default).
pub fn[K] StereoSignal::clip(
  self : StereoSignal[K],
  threshold : &SettingInput,
) -> StereoSignal[K] {
  guard self.id is Some(id) else { return self }
  let (threshold_v, threshold_b) = self.builder.resolve_setting(threshold, 1.0)
  let out = self.builder.add_stereo_node(Clip(id, threshold_v))
  self.builder.attach_bind(out.id, Threshold, threshold_b)
  out
}
