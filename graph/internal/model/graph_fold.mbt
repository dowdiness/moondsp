///|
/// The constant `node` folds to when its inputs' constant values are
/// `constant_of(input)`: the product of a `Mul` or the sum of a `Mix` whose
/// inputs are both constant. Every other node keeps its runtime identity.
pub fn fold_constant(
  node : DspNode[Int32],
  constant_of : (Int32) -> Double?,
) -> Double? {
  match node {
    Mul(left~, right~) =>
      match (constant_of(left), constant_of(right)) {
        (Some(a), Some(b)) => Some(a * b)
        _ => None
      }
    Mix(left~, right~) =>
      match (constant_of(left), constant_of(right)) {
        (Some(a), Some(b)) => Some(a + b)
        _ => None
      }
    _ => None
  }
}
