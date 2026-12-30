///|
/// The constant `node` folds to when its inputs' constant values are
/// `constant_of(input)`: the product of a `Mul`, the sum of a `Mix` or the
/// result of a `Calculate` whose inputs are both constant. Every other node keeps its runtime identity.
pub fn fold_constant(
  node : DspNode[Int32],
  constant_of : (Int32) -> Float?,
) -> Float? {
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
    Calculate(left~, right~, calculation~) =>
      match (constant_of(left), constant_of(right)) {
        (Some(a), Some(b)) => Some(calculation.of(a, b))
        _ => None
      }
    _ => None
  }
}
