// Pinned copies of dsp's generic parameter controls immediately before
// #458 stage C3. Keep these independent of dsp so study comparisons retain
// their original Double arithmetic after the production API changes.

///|
/// The pre-C3 `Smoothable` operation: `keep · current + (1 − keep) · target`
/// in Double, with the value type responsible for preserving its invariant.
pub(open) trait PinnedSmoothable {
  fn toward(Self, Self, Double) -> Self
}

///|
/// `dsp`'s `ParamRamp[T]` before #458 stage C3, pinned with its explicit
/// sample count. Each tick decrements `left`, then applies the weighted mean
/// in Double using `left / (left + 1)`; the last tick takes the target.
pub struct ParamRampPreC3[T] {
  priv mut current : T
  priv mut target : T
  priv mut left : Int32
  priv length : Int32
}

///|
pub fn[T] ParamRampPreC3::ParamRampPreC3(
  initial : T,
  length~ : Int32,
) -> ParamRampPreC3[T] {
  guard length >= 0 else { abort("not a ramp length") }
  { current: initial, target: initial, left: 0, length, }
}

///|
pub fn[T] ParamRampPreC3::current(self : ParamRampPreC3[T]) -> T {
  self.current
}

///|
pub fn[T] ParamRampPreC3::target(self : ParamRampPreC3[T]) -> T {
  self.target
}

///|
pub fn[T] ParamRampPreC3::reset(self : ParamRampPreC3[T], value : T) -> Unit {
  self.current = value
  self.target = value
  self.left = 0
}

///|
pub fn[T : Eq] ParamRampPreC3::set_target(
  self : ParamRampPreC3[T],
  value : T,
) -> Unit {
  guard value != self.target else { return }
  self.target = value
  self.left = self.length
  if self.length == 0 {
    self.current = value
  }
}

///|
pub fn[T : PinnedSmoothable] ParamRampPreC3::tick(
  self : ParamRampPreC3[T],
) -> T {
  guard self.left > 0 else { return self.current }
  let left = self.left - 1
  self.left = left
  self.current = if left == 0 {
    self.target
  } else {
    PinnedSmoothable::toward(
      self.current,
      self.target,
      left.to_double() / (left + 1).to_double(),
    )
  }
  self.current
}

///|
/// `dsp`'s `ParamSmoother[T]` before #458 stage C3, pinned with its own
/// exponential keep weight. A tick keeps a weighted step only when strictly
/// between its endpoints; otherwise it takes the target exactly.
pub struct ParamSmootherPreC3[T] {
  priv mut current : T
  priv mut target : T
  priv keep : Double
}

///|
/// Construct the pre-C3 smoother from its original seconds and sample rate.
/// Zero seconds uses keep 0; other times use `exp(−1 / (seconds · rate))`.
pub fn[T] ParamSmootherPreC3::ParamSmootherPreC3(
  initial : T,
  seconds~ : Double,
  sample_rate~ : Double,
) -> ParamSmootherPreC3[T] {
  let keep = if seconds == 0.0 {
    0.0
  } else {
    @math.exp(-1.0 / (seconds * sample_rate))
  }
  guard keep < 1.0 else { abort("not a smoothing time") }
  { current: initial, target: initial, keep, }
}

///|
pub fn[T] ParamSmootherPreC3::current(self : ParamSmootherPreC3[T]) -> T {
  self.current
}

///|
pub fn[T] ParamSmootherPreC3::target(self : ParamSmootherPreC3[T]) -> T {
  self.target
}

///|
pub fn[T] ParamSmootherPreC3::reset(
  self : ParamSmootherPreC3[T],
  value : T,
) -> Unit {
  self.current = value
  self.target = value
}

///|
pub fn[T] ParamSmootherPreC3::set_target(
  self : ParamSmootherPreC3[T],
  value : T,
) -> Unit {
  self.target = value
}

///|
pub fn[T : PinnedSmoothable + Compare] ParamSmootherPreC3::tick(
  self : ParamSmootherPreC3[T],
) -> T {
  let current = self.current
  let target = self.target
  guard current != target else { return current }
  let next = PinnedSmoothable::toward(current, target, self.keep)
  self.current = if (current < next && next < target) ||
    (target < next && next < current) {
    next
  } else {
    target
  }
  self.current
}
