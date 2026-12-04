///|
/// Whether compile-time constant folding can replace `node` by its value.
pub fn node_is_foldable(node : DspNode) -> Bool {
  node is (Constant(_) | Mul(_) | Mix(_) | Gain(_) | Clip(_))
}

///|
/// The value a foldable `node` takes from constant inputs `input0` and
/// `input1`.
pub fn node_fold_value(
  node : DspNode,
  input0 : Double,
  input1 : Double,
) -> Double {
  match node {
    Constant(value~) => value
    Mul(_) => input0 * input1
    Mix(_) => input0 + input1
    Gain(envelope=None, amount~, ..) => input0 * amount
    Gain(envelope=Some(_), amount~, ..) =>
      @dsp.envelope_gain_sample(input0, input1, amount)
    Clip(threshold~, ..) => @dsp.clip_sample(input0, threshold)
    _ => 0.0
  }
}
