///|
/// Minimal Phase 2 graph node kinds for compiled mono DSP graphs.
#derive(Eq, Debug)
pub(all) enum DspNodeKind {
  Constant
  Oscillator
  Noise
  Adsr
  Biquad
  Delay
  Gain
  Mul
  Mix
  Clip
  Output
  Pan
  StereoGain
  StereoClip
  StereoBiquad
  StereoDelay
  StereoMixDown
  StereoOutput
  SamplePlayer
}

///|
pub extend DspNodeKind with Eq::{not_equal, equal}

///|
pub extend DspNodeKind with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Runtime-updatable numeric graph parameter slots.
#derive(Eq, Debug)
pub(all) enum GraphParamSlot {
  Value0
  Value1
  Value2
  Value3
  Value4
  DelaySamples
}

///|
pub extend GraphParamSlot with Eq::{not_equal, equal}

///|
pub extend GraphParamSlot with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for GraphParamSlot with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphParamSlot with Show::{to_string, output}

///|
/// Unified runtime control kinds for compiled graphs.
#derive(Eq)
pub enum GraphControlKind {
  GateOn
  GateOff
  SetParam
}

///|
pub extend GraphControlKind with Eq::{not_equal, equal}

///|
pub const NYQUIST_RATIO : Double = 0.5

///|
pub const MONO_SIGNAL_SHAPE : Int32 = 0

///|
pub const STEREO_SIGNAL_SHAPE : Int32 = 1

///|
/// Runtime control message for a compiled graph.
#valtype
pub struct GraphControl {
  priv kind : GraphControlKind
  priv node_index : Int32
  priv slot : GraphParamSlot
  priv value : Double
}

///|
fn GraphControl::GraphControl(
  kind : GraphControlKind,
  node_index : Int32,
  slot : GraphParamSlot,
  value : Double,
) -> GraphControl {
  { kind, node_index, slot, value, }
}

///|
pub fn GraphControl::kind(self : GraphControl) -> GraphControlKind {
  self.kind
}

///|
pub fn GraphControl::node_index(self : GraphControl) -> Int32 {
  self.node_index
}

///|
pub fn GraphControl::slot(self : GraphControl) -> GraphParamSlot {
  self.slot
}

///|
pub fn GraphControl::value(self : GraphControl) -> Double {
  self.value
}

///|
/// Flat graph node representation for compiled DSP graphs.
///
/// Design decision: DspNode uses a flat struct with generic fields (value0-value4)
/// rather than per-kind structs or a tagged union with payloads. This is deliberate:
///
/// 1. **Flat memory layout** — all nodes are the same size, enabling fixed-array
///    storage without boxing. Critical for zero-allocation audio processing.
/// 2. **Kind-independent updates** — `set_node_param` writes a slot without
///    knowing the node kind, once `param_domain` has given the slot's domain.
/// 3. **Serialization** — uniform layout simplifies graph serialization for
///    hot-swap and topology editing.
///
/// The cost is that field semantics depend on `kind` — see each constructor
/// (e.g. `DspNode::oscillator`, `DspNode::biquad`) for the field mapping.
pub struct DspNode {
  priv kind : DspNodeKind
  priv input0 : Int32
  priv input1 : Int32
  priv mut value0 : Double
  priv mut value1 : Double
  priv mut value2 : Double
  priv mut value3 : Double
  priv mut value4 : Double
  priv waveform : Waveform
  priv filter_mode : BiquadMode
  priv delay_max_samples : Int32
  priv mut delay_samples : Int32
  priv seed : UInt32
}

///|
fn DspNode::DspNode(
  kind : DspNodeKind,
  input0 : Int32,
  input1 : Int32,
  value0 : Double,
  value1 : Double,
  value2 : Double,
  value3 : Double,
  value4 : Double,
  waveform : Waveform,
  filter_mode : BiquadMode,
  delay_max_samples : Int32,
  delay_samples : Int32,
  seed : UInt32,
) -> DspNode {
  {
    kind,
    input0,
    input1,
    value0,
    value1,
    value2,
    value3,
    value4,
    waveform,
    filter_mode,
    delay_max_samples,
    delay_samples,
    seed,
  }
}

///|
/// Authoring-structural Double equality for graph nodes.
///
/// This is intentionally not IEEE sample equality: invalid authoring graphs may
/// contain NaN while an editor keeps the last-good compiled template alive. Treat
/// NaN as a stable sentinel so unchanged invalid templates can still compare
/// equal in incr-backed pipelines. Normal Double equality already treats +0.0
/// and -0.0 as equal, which is the authoring policy we want.
fn graph_authoring_double_equal(left : Double, right : Double) -> Bool {
  if left.is_nan() && right.is_nan() {
    true
  } else {
    left == right
  }
}

///|
/// Structural equality for authoring graph nodes.
pub impl Eq for DspNode with fn equal(self, other) {
  self.kind == other.kind &&
  self.input0 == other.input0 &&
  self.input1 == other.input1 &&
  graph_authoring_double_equal(self.value0, other.value0) &&
  graph_authoring_double_equal(self.value1, other.value1) &&
  graph_authoring_double_equal(self.value2, other.value2) &&
  graph_authoring_double_equal(self.value3, other.value3) &&
  graph_authoring_double_equal(self.value4, other.value4) &&
  self.waveform == other.waveform &&
  self.filter_mode == other.filter_mode &&
  self.delay_max_samples == other.delay_max_samples &&
  self.delay_samples == other.delay_samples &&
  self.seed == other.seed
}

///|
pub extend DspNode with Eq::{not_equal, equal}

///|
pub fn DspNode::kind(self : DspNode) -> DspNodeKind {
  self.kind
}

///|
pub fn DspNode::input0(self : DspNode) -> Int32 {
  self.input0
}

///|
pub fn DspNode::input1(self : DspNode) -> Int32 {
  self.input1
}

///|
pub fn DspNode::value0(self : DspNode) -> Double {
  self.value0
}

///|
pub fn DspNode::value1(self : DspNode) -> Double {
  self.value1
}

///|
pub fn DspNode::value2(self : DspNode) -> Double {
  self.value2
}

///|
pub fn DspNode::value3(self : DspNode) -> Double {
  self.value3
}

///|
pub fn DspNode::value4(self : DspNode) -> Double {
  self.value4
}

///|
pub fn DspNode::waveform(self : DspNode) -> Waveform {
  self.waveform
}

///|
pub fn DspNode::filter_mode(self : DspNode) -> BiquadMode {
  self.filter_mode
}

///|
pub fn DspNode::delay_max_samples(self : DspNode) -> Int32 {
  self.delay_max_samples
}

///|
pub fn DspNode::delay_samples(self : DspNode) -> Int32 {
  self.delay_samples
}

///|
pub fn DspNode::seed(self : DspNode) -> UInt32 {
  self.seed
}

///|
/// Return an independent node object with the same structural fields.
pub fn clone_node(node : DspNode) -> DspNode {
  DspNode(
    node.kind(),
    node.input0(),
    node.input1(),
    node.value0(),
    node.value1(),
    node.value2(),
    node.value3(),
    node.value4(),
    node.waveform(),
    node.filter_mode(),
    node.delay_max_samples(),
    node.delay_samples(),
    node.seed(),
  )
}

///|
/// Restore runtime-mutable node parameters from a default node.
pub fn restore_node_runtime_params(node : DspNode, defaults : DspNode) -> Unit {
  node.value0 = defaults.value0()
  node.value1 = defaults.value1()
  node.value2 = defaults.value2()
  node.value3 = defaults.value3()
  node.value4 = defaults.value4()
  node.delay_samples = defaults.delay_samples()
}

///|
/// Create a constant-value node.
pub fn DspNode::constant(value : Double) -> DspNode {
  DspNode(
    DspNodeKind::Constant,
    -1,
    -1,
    value,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Create an oscillator node with a fixed frequency.
pub fn DspNode::oscillator(waveform : Waveform, freq : Double) -> DspNode {
  DspNode(
    DspNodeKind::Oscillator,
    -1,
    -1,
    freq,
    0.0,
    0.0,
    0.0,
    0.0,
    waveform,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Create an oscillator node that reads frequency from another node (FM mode).
pub fn DspNode::oscillator_from(input : Int32, waveform : Waveform) -> DspNode {
  DspNode(
    DspNodeKind::Oscillator,
    input,
    -1,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    waveform,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Create a white-noise source node.
pub fn DspNode::noise(seed : UInt32) -> DspNode {
  DspNode(
    DspNodeKind::Noise,
    -1,
    -1,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    seed,
  )
}

///|
/// Create a node that plays a recorded waveform from the compile context's
/// sample store (ADR-0026): sample `number` (value0) at MIDI `pitch` (value1),
/// times `speed` (value2), from `begin` (value3) to `end` (value4) as
/// fractions of the waveform. At the waveform's root pitch and speed 1 it
/// plays the waveform as recorded; a number with no waveform plays silence.
pub fn DspNode::sample_player(
  number~ : Double,
  pitch~ : Double,
  speed~ : Double,
  begin~ : Double = 0.0,
  end~ : Double = 1.0,
) -> DspNode {
  DspNode(
    DspNodeKind::SamplePlayer,
    -1,
    -1,
    number,
    pitch,
    speed,
    begin,
    end,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Create an ADSR envelope source node.
///
/// Use `Dsp::apply_control(GraphControl::gate_on(...))` and
/// `Dsp::apply_control(GraphControl::gate_off(...))` to drive the
/// envelope after compilation.
pub fn DspNode::adsr(
  attack_ms~ : Double,
  decay_ms~ : Double,
  sustain~ : Double,
  release_ms~ : Double,
) -> DspNode {
  DspNode(
    DspNodeKind::Adsr,
    -1,
    -1,
    attack_ms,
    decay_ms,
    sustain,
    release_ms,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Create a fixed-parameter biquad node from one upstream node.
pub fn DspNode::biquad(
  input~ : Int32,
  mode~ : BiquadMode,
  cutoff_hz~ : Double,
  q~ : Double,
) -> DspNode {
  DspNode(
    DspNodeKind::Biquad,
    input,
    -1,
    cutoff_hz,
    q,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    mode,
    0,
    0,
    0U,
  )
}

///|
/// Create a fixed-delay node from one upstream node.
pub fn DspNode::delay(
  input~ : Int32,
  max_delay_samples~ : Int32,
  delay_samples~ : Int32 = graph_default_delay_samples(max_delay_samples),
  feedback~ : Double = 0.0,
) -> DspNode {
  DspNode(
    DspNodeKind::Delay,
    input,
    -1,
    feedback,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    max_delay_samples,
    delay_samples,
    0U,
  )
}

///|
/// Create an in-place gain node from one upstream node.
pub fn DspNode::gain(input : Int32, amount : Double) -> DspNode {
  DspNode(
    DspNodeKind::Gain,
    input,
    -1,
    amount,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Create a gain node with envelope modulation from two upstream nodes.
/// The output is: input_signal * envelope_buffer * amount.
pub fn DspNode::envelope_gain(
  input~ : Int32,
  envelope~ : Int32,
  amount~ : Double,
) -> DspNode {
  DspNode(
    DspNodeKind::Gain,
    input,
    envelope,
    amount,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Create a sample-wise multiply node from two upstream nodes.
pub fn DspNode::mul(left : Int32, right : Int32) -> DspNode {
  DspNode(
    DspNodeKind::Mul,
    left,
    right,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Create a mix node from two upstream nodes.
pub fn DspNode::mix(left : Int32, right : Int32) -> DspNode {
  DspNode(
    DspNodeKind::Mix,
    left,
    right,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Create a clip node from one upstream node.
pub fn DspNode::clip(input : Int32, threshold : Double) -> DspNode {
  DspNode(
    DspNodeKind::Clip,
    input,
    -1,
    threshold,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Mark the final output node.
pub fn DspNode::output(input : Int32) -> DspNode {
  DspNode(
    DspNodeKind::Output,
    input,
    -1,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Create a terminal stereo pan node from one mono upstream node.
pub fn DspNode::pan(input : Int32, position : Double) -> DspNode {
  DspNode(
    DspNodeKind::Pan,
    input,
    -1,
    position,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Create a stereo gain node from one stereo upstream node.
pub fn DspNode::stereo_gain(input~ : Int32, amount~ : Double) -> DspNode {
  DspNode(
    DspNodeKind::StereoGain,
    input,
    -1,
    amount,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Create a stereo clip node from one stereo upstream node.
pub fn DspNode::stereo_clip(input~ : Int32, threshold~ : Double) -> DspNode {
  DspNode(
    DspNodeKind::StereoClip,
    input,
    -1,
    threshold,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Create a stereo biquad node from one stereo upstream node.
pub fn DspNode::stereo_biquad(
  input~ : Int32,
  mode~ : BiquadMode,
  cutoff_hz~ : Double,
  q~ : Double,
) -> DspNode {
  DspNode(
    DspNodeKind::StereoBiquad,
    input,
    -1,
    cutoff_hz,
    q,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    mode,
    0,
    0,
    0U,
  )
}

///|
/// Create a stereo delay node from one stereo upstream node.
pub fn DspNode::stereo_delay(
  input~ : Int32,
  max_delay_samples~ : Int32,
  delay_samples~ : Int32 = graph_default_delay_samples(max_delay_samples),
  feedback~ : Double = 0.0,
) -> DspNode {
  DspNode(
    DspNodeKind::StereoDelay,
    input,
    -1,
    feedback,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    max_delay_samples,
    delay_samples,
    0U,
  )
}

///|
/// Create a fixed-policy stereo-to-mono fold-down node.
pub fn DspNode::stereo_mixdown(input : Int32) -> DspNode {
  DspNode(
    DspNodeKind::StereoMixDown,
    input,
    -1,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Mark the final stereo output node.
pub fn DspNode::stereo_output(input : Int32) -> DspNode {
  DspNode(
    DspNodeKind::StereoOutput,
    input,
    -1,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    Waveform::Sine,
    BiquadMode::LowPass,
    0,
    0,
    0U,
  )
}

///|
/// Create a runtime gate-on control targeting an original authoring index.
pub fn GraphControl::gate_on(node_index : Int32) -> GraphControl {
  GraphControl(
    GraphControlKind::GateOn,
    node_index,
    GraphParamSlot::Value0,
    0.0,
  )
}

///|
/// Create a runtime gate-off control targeting an original authoring index.
pub fn GraphControl::gate_off(node_index : Int32) -> GraphControl {
  GraphControl(
    GraphControlKind::GateOff,
    node_index,
    GraphParamSlot::Value0,
    0.0,
  )
}

///|
/// Create a runtime numeric parameter update targeting an original authoring
/// index.
pub fn GraphControl::set_param(
  node_index : Int32,
  slot : GraphParamSlot,
  value : Double,
) -> GraphControl {
  GraphControl(GraphControlKind::SetParam, node_index, slot, value)
}

///|
pub fn remap_node_inputs(node : DspNode, remap : FixedArray[Int32]) -> DspNode {
  node_with_inputs(
    node,
    input0=remapped_input(node.input0, remap),
    input1=remapped_input(node.input1, remap),
  )
}

///|
pub fn node_with_inputs(
  node : DspNode,
  input0~ : Int32,
  input1~ : Int32,
) -> DspNode {
  DspNode(
    node.kind,
    input0,
    input1,
    node.value0,
    node.value1,
    node.value2,
    node.value3,
    node.value4,
    node.waveform,
    node.filter_mode,
    node.delay_max_samples,
    node.delay_samples,
    node.seed,
  )
}

///|
pub fn node_with_offset_inputs(node : DspNode, offset : Int32) -> DspNode {
  let input0 = if node.input0 >= 0 { node.input0 + offset } else { node.input0 }
  let input1 = if node.input1 >= 0 { node.input1 + offset } else { node.input1 }
  node_with_inputs(node, input0~, input1~)
}

///|
/// What a settable parameter slot accepts: the one statement of parameter
/// domains. A host's raw value is checked against it (`contains`); a bound
/// score value is projected into it (`project`).
#derive(Eq, Debug)
pub(all) enum ParamDomain {
  /// Any finite value.
  Finite
  /// Finite and at least 0: envelope times.
  NonNegative
  /// From 0 to 1: envelope sustain.
  UnitInterval
  /// Finite and above 0: clip threshold, filter Q.
  Positive
  /// Above 0 and below the Nyquist frequency of the graph's sample rate.
  Cutoff
  /// Within the delay line's stable feedback range.
  Feedback
  /// Whole samples from 0 to the node's maximum.
  DelaySamples(Int32)
}

///|
pub extend ParamDomain with Eq::{not_equal, equal}

///|
pub extend ParamDomain with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// The domain of `node`'s `slot`, or `None` when the slot is not settable.
pub fn param_domain(node : DspNode, slot : GraphParamSlot) -> ParamDomain? {
  match (node.kind, slot) {
    (Constant | Gain | Pan | StereoGain, Value0) => Some(Finite)
    // An oscillator driven by an input reads its frequency from that input.
    (Oscillator, Value0) if node.input0 < 0 => Some(Finite)
    (SamplePlayer, Value0 | Value1 | Value2 | Value3 | Value4) => Some(Finite)
    (Adsr, Value0 | Value1 | Value3) => Some(NonNegative)
    (Adsr, Value2) => Some(UnitInterval)
    (Biquad | StereoBiquad, Value0) => Some(Cutoff)
    (Biquad | StereoBiquad, Value1) | (Clip | StereoClip, Value0) =>
      Some(Positive)
    (Delay | StereoDelay, Value0) => Some(Feedback)
    (Delay | StereoDelay, DelaySamples) =>
      Some(DelaySamples(node.delay_max_samples))
    _ => None
  }
}

///|
/// Does `node` accept SetParam on `slot`?
pub fn node_accepts_slot(node : DspNode, slot : GraphParamSlot) -> Bool {
  param_domain(node, slot) is Some(_)
}

///|
/// The largest finite Double.
const MAX_FINITE : Double = 1.7976931348623157e308

///|
/// The smallest positive Double, so every value above 0 is in range.
const MIN_POSITIVE : Double = 4.9406564584124654e-324

///|
/// The value of `[lower, upper]` nearest `value`; `NaN` maps to `lower`.
fn between(value : Double, lower : Double, upper : Double) -> Double {
  if value > upper {
    upper
  } else if value >= lower {
    value
  } else {
    lower
  }
}

///|
/// The largest Double below `value`, for a positive finite `value`.
fn below(value : Double) -> Double {
  (value.reinterpret_as_uint64() - 1UL).reinterpret_as_double()
}

///|
/// Whether `value` lies in the domain, at `sample_rate`.
pub fn ParamDomain::contains(
  self : ParamDomain,
  value : Double,
  sample_rate : Double,
) -> Bool {
  match self {
    Finite => @dsp.is_finite(value)
    NonNegative => @dsp.is_finite(value) && value >= 0.0
    UnitInterval => value >= 0.0 && value <= 1.0
    Positive => @dsp.is_finite(value) && value > 0.0
    Cutoff => value > 0.0 && value < sample_rate * NYQUIST_RATIO
    Feedback =>
      value >= -@dsp.max_feedback_amount() &&
      value <= @dsp.max_feedback_amount()
    DelaySamples(max) =>
      value >= 0.0 && value <= max.to_double() && value.trunc() == value
  }
}

///|
/// The value of the domain nearest `value`, at `sample_rate`. Total, so a
/// bound score value always takes effect; `NaN` maps to the lower bound.
pub fn ParamDomain::project(
  self : ParamDomain,
  value : Double,
  sample_rate : Double,
) -> Double {
  match self {
    Finite => between(value, -MAX_FINITE, MAX_FINITE)
    NonNegative => between(value, 0.0, MAX_FINITE)
    UnitInterval => between(value, 0.0, 1.0)
    Positive => between(value, MIN_POSITIVE, MAX_FINITE)
    Cutoff => between(value, MIN_POSITIVE, below(sample_rate * NYQUIST_RATIO))
    Feedback =>
      between(value, -@dsp.max_feedback_amount(), @dsp.max_feedback_amount())
    DelaySamples(max) => between(value, 0.0, max.to_double()).round()
  }
}

///|
/// Set `node`'s `slot` to `value` in place. The slot is settable and `value`
/// lies in its domain.
pub fn set_node_param(
  node : DspNode,
  slot : GraphParamSlot,
  value : Double,
) -> Unit {
  match slot {
    Value0 => node.value0 = value
    Value1 => node.value1 = value
    Value2 => node.value2 = value
    Value3 => node.value3 = value
    Value4 => node.value4 = value
    DelaySamples => node.delay_samples = value.to_int()
  }
}

///|
/// `node`'s `slot` as a Double.
pub fn node_param(node : DspNode, slot : GraphParamSlot) -> Double {
  match slot {
    Value0 => node.value0
    Value1 => node.value1
    Value2 => node.value2
    Value3 => node.value3
    Value4 => node.value4
    DelaySamples => node.delay_samples.to_double()
  }
}

///|
fn graph_default_delay_samples(value : Int32) -> Int32 {
  if value > 0 {
    value
  } else {
    0
  }
}

///|
fn remapped_input(input : Int32, remap : FixedArray[Int32]) -> Int32 {
  if input >= 0 {
    remap[input]
  } else {
    -1
  }
}

///|
/// A settable parameter of a live node, resolved once against an analyzed
/// template: its authoring index, slot and domain. Every graph compiled from
/// that template has it, so writing to one cannot fail.
#derive(Debug, Eq)
pub(all) struct ParamTarget {
  node : Int32
  slot : GraphParamSlot
  domain : ParamDomain
}

///|
pub extend ParamTarget with Eq::{not_equal, equal}

///|
pub extend ParamTarget with @moonbitlang/core/debug.Debug::{to_repr}
