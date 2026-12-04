///|
/// A graph node whose inputs name other nodes. Only `GraphDocument::of`
/// checks the names.
pub struct DspNode {
  priv node : @model.DspNode[String]
}

///|
/// Raise `InvalidParamValue` for the first parameter of this node, named
/// `name`, outside its domain at every sample rate.
fn DspNode::check_params(
  self : DspNode,
  name : String,
) -> Unit raise GraphDocumentError {
  if @model.invalid_param(self.node) is Some((param, value)) {
    raise InvalidParamValue(name, param, value)
  }
}

///|
/// Structural equality for authoring graph nodes.
pub impl Eq for DspNode with fn equal(self, other) {
  self.node == other.node
}

///|
pub extend DspNode with Eq::{not_equal, equal}

///|
pub fn DspNode::kind(self : DspNode) -> DspNodeKind {
  self.node.kind()
}

///|
/// The names of the node's inputs, in input order.
pub fn DspNode::inputs(self : DspNode) -> Array[String] {
  self.node.inputs()
}

///|
/// Create a constant-value node.
pub fn DspNode::constant(value : Double) -> DspNode {
  { node: @model.DspNode::constant(value), }
}

///|
/// Create an oscillator node with a fixed frequency.
pub fn DspNode::oscillator(waveform : Waveform, freq : Double) -> DspNode {
  { node: @model.DspNode::oscillator(waveform, freq), }
}

///|
/// Create an oscillator node that reads its frequency from node `input` and,
/// when given, its phase offset from node `phase`.
pub fn DspNode::oscillator_from(
  input : String,
  waveform : Waveform,
  phase? : String,
) -> DspNode {
  { node: @model.DspNode::oscillator_from(input, waveform, phase?), }
}

///|
/// Create a white-noise source node.
pub fn DspNode::noise(seed : UInt32) -> DspNode {
  { node: @model.DspNode::noise(seed), }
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
  begin? : Double,
  end? : Double,
) -> DspNode {
  {
    node: @model.DspNode::sample_player(number~, pitch~, speed~, begin?, end?),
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
  { node: @model.DspNode::adsr(attack~, decay~, sustain~, release~), }
}

///|
/// Create a fixed-parameter biquad node from one upstream node.
pub fn DspNode::biquad(
  input~ : String,
  mode~ : BiquadMode,
  cutoff_hz~ : Double,
  q~ : Double,
) -> DspNode {
  { node: @model.DspNode::biquad(input~, mode~, cutoff_hz~, q~), }
}

///|
/// Create a fixed-delay node from one upstream node; times are in seconds.
pub fn DspNode::delay(
  input~ : String,
  max_delay~ : Double,
  delay? : Double,
  feedback? : Double,
) -> DspNode {
  { node: @model.DspNode::delay(input~, max_delay~, delay?, feedback?), }
}

///|
/// Create an in-place gain node from one upstream node.
pub fn DspNode::gain(input : String, amount : Double) -> DspNode {
  { node: @model.DspNode::gain(input, amount), }
}

///|
/// Create a gain node with envelope modulation from two upstream nodes.
pub fn DspNode::envelope_gain(
  input~ : String,
  envelope~ : String,
  amount~ : Double,
) -> DspNode {
  { node: @model.DspNode::envelope_gain(input~, envelope~, amount~), }
}

///|
/// Create a sample-wise multiply node from two upstream nodes.
pub fn DspNode::mul(left : String, right : String) -> DspNode {
  { node: @model.DspNode::mul(left, right), }
}

///|
/// Create a mix node from two upstream nodes.
pub fn DspNode::mix(left : String, right : String) -> DspNode {
  { node: @model.DspNode::mix(left, right), }
}

///|
/// Create a clip node from one upstream node.
pub fn DspNode::clip(input : String, threshold : Double) -> DspNode {
  { node: @model.DspNode::clip(input, threshold), }
}

///|
/// Mark the final output node, mono or stereo as its input is.
pub fn DspNode::output(input : String) -> DspNode {
  { node: @model.DspNode::output(input), }
}

///|
/// Create a pan node: one mono upstream node, panned to stereo.
pub fn DspNode::pan(input : String, position : Double) -> DspNode {
  { node: @model.DspNode::pan(input, position), }
}

///|
/// Create a fixed-policy stereo-to-mono fold-down node from one stereo
/// upstream node.
pub fn DspNode::stereo_mixdown(input : String) -> DspNode {
  { node: @model.DspNode::stereo_mixdown(input), }
}
