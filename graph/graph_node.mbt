///|
/// Public graph facade wrappers for the raw graph model in
/// `graph/internal/model`.
///
/// These wrappers preserve source compatibility for callers that write
/// `@graph.DspNode::constant(...)` while keeping the extracted model package
/// hidden behind the facade.
///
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
pub(all) enum GraphControlKind {
  GateOn
  GateOff
  SetParam
}

///|
pub extend GraphControlKind with Eq::{not_equal, equal}

///|
/// Runtime control message for a compiled graph, addressed by node name.
pub struct GraphControl {
  priv raw : @model.GraphControl
}

///|
fn GraphControl::raw(self : GraphControl) -> @model.GraphControl {
  self.raw
}

///|
pub fn GraphControl::kind(self : GraphControl) -> GraphControlKind {
  graph_control_kind_from_model(self.raw.kind())
}

///|
pub fn GraphControl::node(self : GraphControl) -> String {
  self.raw.node()
}

///|
pub fn GraphControl::slot(self : GraphControl) -> GraphParamSlot {
  graph_param_slot_from_model(self.raw.slot())
}

///|
pub fn GraphControl::value(self : GraphControl) -> Double {
  self.raw.value()
}

///|
/// A graph node whose inputs name other nodes. Only `GraphDocument::of`
/// checks the names.
pub struct DspNode {
  /// The node with every input position unset.
  priv body : @model.DspNode
  priv input0 : String?
  priv input1 : String?
}

///|
fn DspNode::source(body : @model.DspNode) -> DspNode {
  { body, input0: None, input1: None, }
}

///|
fn DspNode::unary(body : @model.DspNode, input : String) -> DspNode {
  { body, input0: Some(input), input1: None, }
}

///|
fn DspNode::binary(
  body : @model.DspNode,
  input0 : String,
  input1 : String,
) -> DspNode {
  { body, input0: Some(input0), input1: Some(input1), }
}

///|
/// The node `raw` with its input positions named by `names`.
fn DspNode::named(raw : @model.DspNode, names : FixedArray[String]) -> DspNode {
  {
    body: @model.node_with_inputs(raw, input0=-1, input1=-1),
    input0: if raw.input0() >= 0 {
      Some(names[raw.input0()])
    } else {
      None
    },
    input1: if raw.input1() >= 0 {
      Some(names[raw.input1()])
    } else {
      None
    },
  }
}

///|
/// This node with each input name replaced by its position in `names`.
fn DspNode::resolve(
  self : DspNode,
  names : FixedArray[String],
) -> @model.DspNode raise @authoring.GraphDocumentError {
  fn position(input : String?) -> Int32 raise @authoring.GraphDocumentError {
    match input {
      None => -1
      Some(name) => {
        let position = @model.name_position(names, name)
        guard position >= 0 else {
          raise @authoring.GraphDocumentError::MissingNodeId(name)
        }
        position
      }
    }
  }
  @model.node_with_inputs(
    self.body,
    input0=position(self.input0),
    input1=position(self.input1),
  )
}

///|
/// Structural equality for authoring graph nodes.
pub impl Eq for DspNode with fn equal(self, other) {
  self.body == other.body &&
  self.input0 == other.input0 &&
  self.input1 == other.input1
}

///|
pub extend DspNode with Eq::{not_equal, equal}

///|
pub fn DspNode::kind(self : DspNode) -> DspNodeKind {
  dsp_node_kind_from_model(self.body.kind())
}

///|
pub fn DspNode::input0(self : DspNode) -> String? {
  self.input0
}

///|
pub fn DspNode::input1(self : DspNode) -> String? {
  self.input1
}

///|
pub fn DspNode::value0(self : DspNode) -> Double {
  self.body.value0()
}

///|
pub fn DspNode::value1(self : DspNode) -> Double {
  self.body.value1()
}

///|
pub fn DspNode::value2(self : DspNode) -> Double {
  self.body.value2()
}

///|
pub fn DspNode::value3(self : DspNode) -> Double {
  self.body.value3()
}

///|
pub fn DspNode::value4(self : DspNode) -> Double {
  self.body.value4()
}

///|
pub fn DspNode::waveform(self : DspNode) -> Waveform {
  self.body.waveform()
}

///|
pub fn DspNode::filter_mode(self : DspNode) -> BiquadMode {
  self.body.filter_mode()
}

///|
pub fn DspNode::delay_max_samples(self : DspNode) -> Int32 {
  self.body.delay_max_samples()
}

///|
pub fn DspNode::delay_samples(self : DspNode) -> Int32 {
  self.body.delay_samples()
}

///|
pub fn DspNode::seed(self : DspNode) -> UInt32 {
  self.body.seed()
}

///|
/// Create a constant-value node.
pub fn DspNode::constant(value : Double) -> DspNode {
  DspNode::source(@model.DspNode::constant(value))
}

///|
/// Create an oscillator node with a fixed frequency.
pub fn DspNode::oscillator(waveform : Waveform, freq : Double) -> DspNode {
  DspNode::source(@model.DspNode::oscillator(waveform, freq))
}

///|
/// Create an oscillator node that reads frequency from another node (FM mode).
pub fn DspNode::oscillator_from(input : String, waveform : Waveform) -> DspNode {
  DspNode::unary(@model.DspNode::oscillator_from(-1, waveform), input)
}

///|
/// Create a white-noise source node.
pub fn DspNode::noise(seed : UInt32) -> DspNode {
  DspNode::source(@model.DspNode::noise(seed))
}

///|
/// Create a node that plays sample `number` of the compile context's sample
/// store at MIDI `pitch`, times `speed`, from `begin` to `end` as fractions
/// of the waveform (ADR-0026). Slots: `Value0` number, `Value1` pitch,
/// `Value2` speed, `Value3` begin, `Value4` end. A voice reads `begin` and
/// `end` once, when it starts its waveform.
pub fn DspNode::sample_player(
  number~ : Double,
  pitch~ : Double,
  speed~ : Double,
  begin~ : Double = 0.0,
  end~ : Double = 1.0,
) -> DspNode {
  DspNode::source(
    @model.DspNode::sample_player(number~, pitch~, speed~, begin~, end~),
  )
}

///|
/// Create an ADSR envelope source node.
pub fn DspNode::adsr(
  attack_ms~ : Double,
  decay_ms~ : Double,
  sustain~ : Double,
  release_ms~ : Double,
) -> DspNode {
  DspNode::source(
    @model.DspNode::adsr(attack_ms~, decay_ms~, sustain~, release_ms~),
  )
}

///|
/// Create a fixed-parameter biquad node from one upstream node.
pub fn DspNode::biquad(
  input~ : String,
  mode~ : BiquadMode,
  cutoff_hz~ : Double,
  q~ : Double,
) -> DspNode {
  DspNode::unary(@model.DspNode::biquad(input=-1, mode~, cutoff_hz~, q~), input)
}

///|
/// Create a fixed-delay node from one upstream node.
pub fn DspNode::delay(
  input~ : String,
  max_delay_samples~ : Int32,
  delay_samples~ : Int32 = graph_default_delay_samples(max_delay_samples),
  feedback~ : Double = 0.0,
) -> DspNode {
  DspNode::unary(
    @model.DspNode::delay(
      input=-1,
      max_delay_samples~,
      delay_samples~,
      feedback~,
    ),
    input,
  )
}

///|
/// Create an in-place gain node from one upstream node.
pub fn DspNode::gain(input : String, amount : Double) -> DspNode {
  DspNode::unary(@model.DspNode::gain(-1, amount), input)
}

///|
/// Create a gain node with envelope modulation from two upstream nodes.
pub fn DspNode::envelope_gain(
  input~ : String,
  envelope~ : String,
  amount~ : Double,
) -> DspNode {
  DspNode::binary(
    @model.DspNode::envelope_gain(input=-1, envelope=-1, amount~),
    input,
    envelope,
  )
}

///|
/// Create a sample-wise multiply node from two upstream nodes.
pub fn DspNode::mul(left : String, right : String) -> DspNode {
  DspNode::binary(@model.DspNode::mul(-1, -1), left, right)
}

///|
/// Create a mix node from two upstream nodes.
pub fn DspNode::mix(left : String, right : String) -> DspNode {
  DspNode::binary(@model.DspNode::mix(-1, -1), left, right)
}

///|
/// Create a clip node from one upstream node.
pub fn DspNode::clip(input : String, threshold : Double) -> DspNode {
  DspNode::unary(@model.DspNode::clip(-1, threshold), input)
}

///|
/// Mark the final output node.
pub fn DspNode::output(input : String) -> DspNode {
  DspNode::unary(@model.DspNode::output(-1), input)
}

///|
/// Create a terminal stereo pan node from one mono upstream node.
pub fn DspNode::pan(input : String, position : Double) -> DspNode {
  DspNode::unary(@model.DspNode::pan(-1, position), input)
}

///|
/// Create a stereo gain node from one stereo upstream node.
pub fn DspNode::stereo_gain(input~ : String, amount~ : Double) -> DspNode {
  DspNode::unary(@model.DspNode::stereo_gain(input=-1, amount~), input)
}

///|
/// Create a stereo clip node from one stereo upstream node.
pub fn DspNode::stereo_clip(input~ : String, threshold~ : Double) -> DspNode {
  DspNode::unary(@model.DspNode::stereo_clip(input=-1, threshold~), input)
}

///|
/// Create a stereo biquad node from one stereo upstream node.
pub fn DspNode::stereo_biquad(
  input~ : String,
  mode~ : BiquadMode,
  cutoff_hz~ : Double,
  q~ : Double,
) -> DspNode {
  DspNode::unary(
    @model.DspNode::stereo_biquad(input=-1, mode~, cutoff_hz~, q~),
    input,
  )
}

///|
/// Create a stereo delay node from one stereo upstream node.
pub fn DspNode::stereo_delay(
  input~ : String,
  max_delay_samples~ : Int32,
  delay_samples~ : Int32 = graph_default_delay_samples(max_delay_samples),
  feedback~ : Double = 0.0,
) -> DspNode {
  DspNode::unary(
    @model.DspNode::stereo_delay(
      input=-1,
      max_delay_samples~,
      delay_samples~,
      feedback~,
    ),
    input,
  )
}

///|
/// Create a fixed-policy stereo-to-mono fold-down node.
pub fn DspNode::stereo_mixdown(input : String) -> DspNode {
  DspNode::unary(@model.DspNode::stereo_mixdown(-1), input)
}

///|
/// Mark the final stereo output node.
pub fn DspNode::stereo_output(input : String) -> DspNode {
  DspNode::unary(@model.DspNode::stereo_output(-1), input)
}

///|
/// Open the gate of the envelope named `node`.
pub fn GraphControl::gate_on(node : String) -> GraphControl {
  { raw: @model.GraphControl::gate_on(node), }
}

///|
/// Close the gate of the envelope named `node`.
pub fn GraphControl::gate_off(node : String) -> GraphControl {
  { raw: @model.GraphControl::gate_off(node), }
}

///|
/// Set parameter `slot` of the node named `node`.
pub fn GraphControl::set_param(
  node : String,
  slot : GraphParamSlot,
  value : Double,
) -> GraphControl {
  { raw: @model.GraphControl::set_param(node, slot.to_model(), value), }
}

///|
/// Structural check: does this node kind accept SetParam on the given slot?
pub fn node_accepts_slot(node : DspNode, slot : GraphParamSlot) -> Bool {
  @model.node_accepts_slot(node.shape(), slot.to_model())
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
fn dsp_node_kind_from_model(kind : @model.DspNodeKind) -> DspNodeKind {
  match kind {
    @model.DspNodeKind::Constant => DspNodeKind::Constant
    @model.DspNodeKind::Oscillator => DspNodeKind::Oscillator
    @model.DspNodeKind::Noise => DspNodeKind::Noise
    @model.DspNodeKind::Adsr => DspNodeKind::Adsr
    @model.DspNodeKind::Biquad => DspNodeKind::Biquad
    @model.DspNodeKind::Delay => DspNodeKind::Delay
    @model.DspNodeKind::Gain => DspNodeKind::Gain
    @model.DspNodeKind::Mul => DspNodeKind::Mul
    @model.DspNodeKind::Mix => DspNodeKind::Mix
    @model.DspNodeKind::Clip => DspNodeKind::Clip
    @model.DspNodeKind::Output => DspNodeKind::Output
    @model.DspNodeKind::Pan => DspNodeKind::Pan
    @model.DspNodeKind::StereoGain => DspNodeKind::StereoGain
    @model.DspNodeKind::StereoClip => DspNodeKind::StereoClip
    @model.DspNodeKind::StereoBiquad => DspNodeKind::StereoBiquad
    @model.DspNodeKind::StereoDelay => DspNodeKind::StereoDelay
    @model.DspNodeKind::StereoMixDown => DspNodeKind::StereoMixDown
    @model.DspNodeKind::StereoOutput => DspNodeKind::StereoOutput
    @model.DspNodeKind::SamplePlayer => DspNodeKind::SamplePlayer
  }
}

///|
fn GraphParamSlot::to_model(self : GraphParamSlot) -> @model.GraphParamSlot {
  match self {
    Value0 => @model.GraphParamSlot::Value0
    Value1 => @model.GraphParamSlot::Value1
    Value2 => @model.GraphParamSlot::Value2
    Value3 => @model.GraphParamSlot::Value3
    Value4 => @model.GraphParamSlot::Value4
    DelaySamples => @model.GraphParamSlot::DelaySamples
  }
}

///|
fn graph_param_slot_from_model(slot : @model.GraphParamSlot) -> GraphParamSlot {
  match slot {
    @model.GraphParamSlot::Value0 => GraphParamSlot::Value0
    @model.GraphParamSlot::Value1 => GraphParamSlot::Value1
    @model.GraphParamSlot::Value2 => GraphParamSlot::Value2
    @model.GraphParamSlot::Value3 => GraphParamSlot::Value3
    @model.GraphParamSlot::Value4 => GraphParamSlot::Value4
    @model.GraphParamSlot::DelaySamples => GraphParamSlot::DelaySamples
  }
}

///|
fn graph_control_kind_from_model(
  kind : @model.GraphControlKind,
) -> GraphControlKind {
  match kind {
    @model.GraphControlKind::GateOn => GraphControlKind::GateOn
    @model.GraphControlKind::GateOff => GraphControlKind::GateOff
    @model.GraphControlKind::SetParam => GraphControlKind::SetParam
  }
}
