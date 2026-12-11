///|
/// A graph node whose inputs name other nodes. Only `GraphDocument::of`
/// checks the names.
pub struct Node {
  priv node : @model.DspNode[String]
}

///|
/// Raise `InvalidParamValue` for the first parameter of this node, named
/// `name`, outside its domain at every sample rate.
fn Node::check_params(self : Node, name : String) -> Unit raise PatchError {
  if @model.invalid_param(self.node) is Some((param, value)) {
    raise InvalidParamValue(name, param, value)
  }
}

///|
/// Structural equality for authoring graph nodes.
pub impl Eq for Node with fn equal(self, other) {
  self.node == other.node
}

///|
pub extend Node with Eq::{not_equal, equal}

///|
pub fn Node::kind(self : Node) -> NodeKind {
  self.node.kind()
}

///|
/// The names of the node's inputs, in input order.
pub fn Node::inputs(self : Node) -> Array[String] {
  self.node.inputs()
}

///|
/// Create a constant-value node.
pub fn Node::constant(value : Double) -> Node {
  { node: @model.DspNode::constant(value), }
}

///|
/// Create a control-rate parameter source node (never constant-folded).
pub fn Node::param(default : Double) -> Node {
  { node: @model.DspNode::param(default), }
}

///|
/// Create an oscillator node with a fixed frequency.
pub fn Node::oscillator(waveform : Waveform, freq : Double) -> Node {
  { node: @model.DspNode::oscillator(waveform, freq), }
}

///|
/// Create an oscillator node that reads its frequency from node `input` and,
/// when given, its phase offset from node `phase`.
pub fn Node::oscillator_from(
  input : String,
  waveform : Waveform,
  phase? : String,
) -> Node {
  { node: @model.DspNode::oscillator_from(input, waveform, phase?), }
}

///|
/// Create a white-noise source node.
pub fn Node::noise(seed : UInt32) -> Node {
  { node: @model.DspNode::noise(seed), }
}

///|
/// Create a node that plays sample `number` of the compile context's sample
/// store at MIDI `pitch`, times `speed`, from `begin` to `end` as fractions
/// of the waveform (ADR-0026). A voice reads `begin` and `end` once, when it
/// starts its waveform.
pub fn Node::sample_player(
  number~ : Double,
  pitch~ : Double,
  speed~ : Double,
  begin? : Double,
  end? : Double,
) -> Node {
  {
    node: @model.DspNode::sample_player(number~, pitch~, speed~, begin?, end?),
  }
}

///|
/// Create an ADSR envelope source node; times are in seconds.
pub fn Node::adsr(
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
) -> Node {
  { node: @model.DspNode::adsr(attack~, decay~, sustain~, release~), }
}

///|
/// Create a fixed-parameter biquad node from one upstream node.
pub fn Node::biquad(
  input~ : String,
  mode~ : BiquadMode,
  cutoff_hz~ : Double,
  q~ : Double,
) -> Node {
  { node: @model.DspNode::biquad(input~, mode~, cutoff_hz~, q~), }
}

///|
/// Create a fixed-delay node from one upstream node; times are in seconds.
pub fn Node::delay(
  input~ : String,
  max_delay~ : Double,
  delay? : Double,
  feedback? : Double,
) -> Node {
  { node: @model.DspNode::delay(input~, max_delay~, delay?, feedback?), }
}

///|
/// Create an in-place gain node from one upstream node.
pub fn Node::gain(input : String, amount : Double) -> Node {
  { node: @model.DspNode::gain(input, amount), }
}

///|
/// Create a gain node with envelope modulation from two upstream nodes.
pub fn Node::envelope_gain(
  input~ : String,
  envelope~ : String,
  level~ : Double,
) -> Node {
  { node: @model.DspNode::envelope_gain(input~, envelope~, level~), }
}

///|
/// Create a sample-wise multiply node from two upstream nodes.
pub fn Node::mul(left : String, right : String) -> Node {
  { node: @model.DspNode::mul(left, right), }
}

///|
/// Create a mix node from two upstream nodes.
pub fn Node::mix(left : String, right : String) -> Node {
  { node: @model.DspNode::mix(left, right), }
}

///|
/// Create a clip node from one upstream node.
pub fn Node::clip(input : String, threshold : Double) -> Node {
  { node: @model.DspNode::clip(input, threshold), }
}

///|
/// Mark the final output node, mono or stereo as its input is.
pub fn Node::output(input : String) -> Node {
  { node: @model.DspNode::output(input), }
}

///|
/// Create a pan node: one mono upstream node, panned to stereo.
pub fn Node::pan(input : String, position : Double) -> Node {
  { node: @model.DspNode::pan(input, position), }
}

///|
/// Create a fixed-policy stereo-to-mono fold-down node from one stereo
/// upstream node.
pub fn Node::stereo_mixdown(input : String) -> Node {
  { node: @model.DspNode::stereo_mixdown(input), }
}
