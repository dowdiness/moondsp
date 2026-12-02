///|
/// Public graph facade wrappers for the raw graph model in
/// `graph/internal/model`.
///
/// These wrappers preserve source compatibility for callers that write
/// `@graph.DspNode::constant(...)` while keeping the extracted model package
/// hidden behind the facade.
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
  StereoMixDown
  SamplePlayer
}

///|
pub extend DspNodeKind with Eq::{not_equal, equal}

///|
pub extend DspNodeKind with @moonbitlang/core/debug.Debug::{to_repr}

///|
#derive(Eq, Debug)
pub(all) enum Channels {
  Mono
  Stereo
}

///|
pub extend Channels with Eq::{not_equal, equal}

///|
pub extend Channels with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Runtime-updatable numeric graph parameters, named by what they set.
#derive(Eq, Debug)
pub(all) enum GraphParam {
  Value
  Frequency
  Amount
  Position
  Threshold
  Cutoff
  Q
  Feedback
  DelayTime
  Attack
  Decay
  Sustain
  Release
  Number
  Pitch
  Speed
  Begin
  End
}

///|
pub extend GraphParam with Eq::{not_equal, equal}

///|
pub extend GraphParam with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for GraphParam with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphParam with Show::{to_string, output}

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
pub fn GraphControl::param(self : GraphControl) -> GraphParam {
  graph_param_from_model(self.raw.param())
}

///|
pub fn GraphControl::value(self : GraphControl) -> Double {
  self.raw.value()
}

///|
/// A graph node whose inputs name other nodes. Only `GraphDocument::of`
/// checks the names.
pub struct DspNode {
  /// The node reading its input `i` at position `i`.
  priv body : @model.DspNode
  /// Each input's name, in input order.
  priv inputs : Array[String]
}

///|
/// The node `raw` with its input positions named by `names`.
fn DspNode::named(raw : @model.DspNode, names : FixedArray[String]) -> DspNode {
  let mut slot = 0
  {
    body: @model.map_node_inputs(raw, _ => {
      slot += 1
      slot - 1
    }),
    inputs: raw.inputs().map(input => names[input]),
  }
}

///|
/// This node with each input name replaced by `position(name)`, or the first
/// input name whose position is -1.
fn DspNode::resolve(
  self : DspNode,
  position : (String) -> Int32,
) -> Result[@model.DspNode, String] {
  let positions = self.inputs.map(position)
  for slot, at in positions {
    guard at >= 0 else { return Err(self.inputs[slot]) }
  }
  Ok(@model.map_node_inputs(self.body, slot => positions[slot]))
}

///|
/// Raise `InvalidParamValue` for the first parameter of this node, named
/// `name`, outside its domain at every sample rate.
fn DspNode::check_params(
  self : DspNode,
  name : String,
) -> Unit raise GraphDocumentError {
  if @model.invalid_param(self.body) is Some((param, value)) {
    raise InvalidParamValue(name, graph_param_from_model(param), value)
  }
}

///|
/// Structural equality for authoring graph nodes.
pub impl Eq for DspNode with fn equal(self, other) {
  self.body == other.body && self.inputs == other.inputs
}

///|
pub extend DspNode with Eq::{not_equal, equal}

///|
pub fn DspNode::kind(self : DspNode) -> DspNodeKind {
  dsp_node_kind_from_model(self.body.kind())
}

///|
/// The names of the node's inputs, in input order.
pub fn DspNode::inputs(self : DspNode) -> Array[String] {
  self.inputs.copy()
}

///|
/// Create a constant-value node.
pub fn DspNode::constant(value : Double) -> DspNode {
  { body: @model.DspNode::constant(value), inputs: [], }
}

///|
/// Create an oscillator node with a fixed frequency.
pub fn DspNode::oscillator(waveform : Waveform, freq : Double) -> DspNode {
  { body: @model.DspNode::oscillator(waveform, freq), inputs: [], }
}

///|
/// Create an oscillator node that reads frequency from another node (FM mode).
pub fn DspNode::oscillator_from(input : String, waveform : Waveform) -> DspNode {
  { body: @model.DspNode::oscillator_from(0, waveform), inputs: [input], }
}

///|
/// Create a white-noise source node.
pub fn DspNode::noise(seed : UInt32) -> DspNode {
  { body: @model.DspNode::noise(seed), inputs: [], }
}

///|
/// Create a node that plays sample `number` of the compile context's sample
/// store at MIDI `pitch`, times `speed`, from `begin` to `end` as fractions
/// of the waveform (ADR-0026). A voice reads `begin` and `end` once, when it
/// starts its waveform.
pub fn DspNode::sample_player(
  number~ : Double,
  pitch~ : Double,
  speed~ : Double,
  begin~ : Double = 0.0,
  end~ : Double = 1.0,
) -> DspNode {
  {
    body: @model.DspNode::sample_player(number~, pitch~, speed~, begin~, end~),
    inputs: [],
  }
}

///|
/// Create an ADSR envelope source node; times are in seconds.
pub fn DspNode::adsr(
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
) -> DspNode {
  {
    body: @model.DspNode::adsr(attack~, decay~, sustain~, release~),
    inputs: [],
  }
}

///|
/// Create a fixed-parameter biquad node from one upstream node.
pub fn DspNode::biquad(
  input~ : String,
  mode~ : BiquadMode,
  cutoff_hz~ : Double,
  q~ : Double,
) -> DspNode {
  {
    body: @model.DspNode::biquad(input=0, mode~, cutoff_hz~, q~),
    inputs: [input],
  }
}

///|
/// Create a fixed-delay node from one upstream node; times are in seconds.
pub fn DspNode::delay(
  input~ : String,
  max_delay~ : Double,
  delay~ : Double = max_delay,
  feedback~ : Double = 0.0,
) -> DspNode {
  {
    body: @model.DspNode::delay(input=0, max_delay~, delay~, feedback~),
    inputs: [input],
  }
}

///|
/// Create an in-place gain node from one upstream node.
pub fn DspNode::gain(input : String, amount : Double) -> DspNode {
  { body: @model.DspNode::gain(0, amount), inputs: [input], }
}

///|
/// Create a gain node with envelope modulation from two upstream nodes.
pub fn DspNode::envelope_gain(
  input~ : String,
  envelope~ : String,
  amount~ : Double,
) -> DspNode {
  {
    body: @model.DspNode::envelope_gain(input=0, envelope=1, amount~),
    inputs: [input, envelope],
  }
}

///|
/// Create a sample-wise multiply node from two upstream nodes.
pub fn DspNode::mul(left : String, right : String) -> DspNode {
  { body: @model.DspNode::mul(0, 1), inputs: [left, right], }
}

///|
/// Create a mix node from two upstream nodes.
pub fn DspNode::mix(left : String, right : String) -> DspNode {
  { body: @model.DspNode::mix(0, 1), inputs: [left, right], }
}

///|
/// Create a clip node from one upstream node.
pub fn DspNode::clip(input : String, threshold : Double) -> DspNode {
  { body: @model.DspNode::clip(0, threshold), inputs: [input], }
}

///|
/// Mark the final output node, mono or stereo as its input is.
pub fn DspNode::output(input : String) -> DspNode {
  { body: @model.DspNode::output(0), inputs: [input], }
}

///|
/// Create a pan node: one mono upstream node, panned to stereo.
pub fn DspNode::pan(input : String, position : Double) -> DspNode {
  { body: @model.DspNode::pan(0, position), inputs: [input], }
}

///|
/// Create a fixed-policy stereo-to-mono fold-down node from one stereo
/// upstream node.
pub fn DspNode::stereo_mixdown(input : String) -> DspNode {
  { body: @model.DspNode::stereo_mixdown(0), inputs: [input], }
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
/// Set parameter `param` of the node named `node`.
pub fn GraphControl::set_param(
  node : String,
  param : GraphParam,
  value : Double,
) -> GraphControl {
  { raw: @model.GraphControl::set_param(node, param.to_model(), value), }
}

///|
/// Structural check: does this node kind accept SetParam on `param`?
pub fn node_accepts_param(node : DspNode, param : GraphParam) -> Bool {
  @model.node_accepts_param(node.body, param.to_model())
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
    @model.DspNodeKind::StereoMixDown => DspNodeKind::StereoMixDown
    @model.DspNodeKind::SamplePlayer => DspNodeKind::SamplePlayer
  }
}

///|
fn channels_from_model(channels : @model.Channels) -> Channels {
  match channels {
    @model.Channels::Mono => Channels::Mono
    @model.Channels::Stereo => Channels::Stereo
  }
}

///|
fn GraphParam::to_model(self : GraphParam) -> @model.GraphParam {
  match self {
    Value => @model.GraphParam::Value
    Frequency => @model.GraphParam::Frequency
    Amount => @model.GraphParam::Amount
    Position => @model.GraphParam::Position
    Threshold => @model.GraphParam::Threshold
    Cutoff => @model.GraphParam::Cutoff
    Q => @model.GraphParam::Q
    Feedback => @model.GraphParam::Feedback
    DelayTime => @model.GraphParam::DelayTime
    Attack => @model.GraphParam::Attack
    Decay => @model.GraphParam::Decay
    Sustain => @model.GraphParam::Sustain
    Release => @model.GraphParam::Release
    Number => @model.GraphParam::Number
    Pitch => @model.GraphParam::Pitch
    Speed => @model.GraphParam::Speed
    Begin => @model.GraphParam::Begin
    End => @model.GraphParam::End
  }
}

///|
fn graph_param_from_model(param : @model.GraphParam) -> GraphParam {
  match param {
    Value => GraphParam::Value
    Frequency => GraphParam::Frequency
    Amount => GraphParam::Amount
    Position => GraphParam::Position
    Threshold => GraphParam::Threshold
    Cutoff => GraphParam::Cutoff
    Q => GraphParam::Q
    Feedback => GraphParam::Feedback
    DelayTime => GraphParam::DelayTime
    Attack => GraphParam::Attack
    Decay => GraphParam::Decay
    Sustain => GraphParam::Sustain
    Release => GraphParam::Release
    Number => GraphParam::Number
    Pitch => GraphParam::Pitch
    Speed => GraphParam::Speed
    Begin => GraphParam::Begin
    End => GraphParam::End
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
