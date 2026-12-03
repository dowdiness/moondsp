///|
/// Capability trait for compile-time constant folding.
pub trait NodeFoldable {
  fn is_foldable(Self) -> Bool
  fn fold_value(Self, Double, Double) -> Double
}

///|
/// Capability trait for stateful node identification.
pub trait NodeStateful {
  fn is_stateful(Self) -> Bool
}

///|
/// Capability trait for topology editing queries.
pub trait NodeEditable: NodeFoldable {
  fn can_insert_after(Self) -> Bool
  fn can_delete(Self) -> Bool
}

///|
pub impl NodeFoldable for DspNode with fn is_foldable(self) -> Bool {
  self is (Constant(_) | Mul(_) | Mix(_) | Gain(_) | Clip(_))
}

///|
pub extend DspNode with NodeFoldable::{is_foldable, fold_value}

///|
pub impl NodeFoldable for DspNode with fn fold_value(
  self,
  input0 : Double,
  input1 : Double,
) -> Double {
  match self {
    Constant(value~) => value.val
    Mul(_) => input0 * input1
    Mix(_) => input0 + input1
    Gain(envelope=None, amount~, ..) => input0 * amount.val
    Gain(envelope=Some(_), amount~, ..) =>
      @dsp.envelope_gain_sample(input0, input1, amount.val)
    Clip(threshold~, ..) => @dsp.clip_sample(input0, threshold.val)
    _ => 0.0
  }
}

///|
pub impl NodeStateful for DspNode with fn is_stateful(self) -> Bool {
  self
  is (Oscillator(_)
  | OscillatorFrom(_)
  | Noise(_)
  | SamplePlayer(_)
  | Adsr(_)
  | Biquad(_)
  | Delay(_))
}

///|
pub extend DspNode with NodeStateful::{is_stateful}

///|
pub impl NodeEditable for DspNode with fn can_insert_after(self) -> Bool {
  !(self is Output(_))
}

///|
pub extend DspNode with NodeEditable::{can_insert_after, can_delete}

///|
pub impl NodeEditable for DspNode with fn can_delete(self) -> Bool {
  !(self is (Output(_) | Mul(_) | Mix(_) | Gain(envelope=Some(_), ..)))
}

///|
pub fn node_is_foldable(node : DspNode) -> Bool {
  NodeFoldable::is_foldable(node)
}

///|
pub fn node_fold_value(
  node : DspNode,
  input0 : Double,
  input1 : Double,
) -> Double {
  NodeFoldable::fold_value(node, input0, input1)
}

///|
pub fn node_is_stateful(node : DspNode) -> Bool {
  NodeStateful::is_stateful(node)
}

///|
pub fn node_can_insert_after(node : DspNode) -> Bool {
  NodeEditable::can_insert_after(node)
}

///|
pub fn node_can_delete(node : DspNode) -> Bool {
  NodeEditable::can_delete(node)
}
