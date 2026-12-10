///|
/// Map a bipolar signal in `[-1, 1]` linearly to `[from, to]`.
/// Only requires `ArithSym`.
pub fn[T : ArithSym] scale_bipolar(
  input : T,
  from~ : Double,
  to~ : Double,
) -> T {
  T::mix(
    T::mul(T::mix(input, T::constant(1.0)), T::constant(0.5 * (to - from))),
    T::constant(from),
  )
}

///|
/// Map a unipolar signal in `[0, 1]` linearly to `[from, to]`.
/// Only requires `ArithSym`.
pub fn[T : ArithSym] scale_unit(input : T, from~ : Double, to~ : Double) -> T {
  T::mix(T::mul(input, T::constant(to - from)), T::constant(from))
}

///|
/// Map a signal linearly from `[from_min, from_max]` to `[to_min, to_max]`.
/// Only requires `ArithSym`.
pub fn[T : ArithSym] remap(
  input : T,
  from_min~ : Double,
  from_max~ : Double,
  to_min~ : Double,
  to_max~ : Double,
) -> T {
  if from_max == from_min {
    return T::constant(to_min)
  }
  let scale = (to_max - to_min) / (from_max - from_min)
  T::mix(
    T::mul(T::mix(input, T::constant(-from_min)), T::constant(scale)),
    T::constant(to_min),
  )
}
