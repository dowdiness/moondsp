///|
/// A one-pole time constant at a sample rate, checked once: the share of the
/// remaining distance covered each tick, `1 − exp(−1 / (seconds · rate))`,
/// from 2⁻²⁴ to 1.
#valtype
pub struct Smoothing {
  priv rest : Float
}

///|
/// The smallest share accepted, 2⁻²⁴: a carry in [1/2, 1) moves by at least
/// one binary32 step a tick, so a glide's last unit arrives. About 349.5 s
/// at 48 kHz. The bound is conservative: a carry stalls only from a share of
/// 2⁻²⁵ (about 699 s), half a step, down.
const MIN_SHARE : Float = 5.9604644775390625e-8

///|
/// The smoothing of `seconds` at `sample_rate` Hz; 0 seconds moves in one
/// tick. Refused when `seconds` is negative or not finite, `sample_rate` is
/// not positive and finite, or the share is below 2⁻²⁴ (a time constant
/// whose product with the rate overflows has a share of 0).
pub fn Smoothing::of_seconds(
  seconds : Double,
  sample_rate : Double,
) -> Smoothing raise InvalidSetting {
  let seconds = checked_seconds(seconds)
  let sample_rate = checked_rate(sample_rate)
  // `expm1` keeps the share's precision when it is tiny.
  let rest = if seconds == 0.0 {
    1.0
  } else {
    -@math.expm1(-1.0 / (seconds * sample_rate))
  }
  let rest = Float::from_double(rest)
  guard rest >= MIN_SHARE else { raise TooSlow }
  { rest, }
}

///|
/// The share of the remaining distance covered each tick.
pub fn Smoothing::share(self : Smoothing) -> Float {
  self.rest
}

///|
/// A one-pole glide between Q0.32 phase steps. The step is an exact integer;
/// each tick moves it by the share of its distance to the target plus the
/// carried fraction, truncated to whole units, and carries what is left. A
/// tick rounds the distance (beyond 2²⁴ units), the product and the sum in
/// binary32. With a share of at least 2⁻²⁴ the carry always grows, so no
/// glide stalls. A move at least as long as the binary32 distance takes the
/// target, which also covers a distance that rounds short: every step lies
/// between the start and the target, the glide is monotone, and it ends on
/// the target.
pub struct StepSmoother {
  priv mut current : Int32
  priv mut target : Int32
  priv mut carry : Float
  priv rest : Float
}

///|
pub fn StepSmoother::StepSmoother(
  initial : StepQ32,
  smoothing~ : Smoothing,
) -> StepSmoother {
  {
    current: initial.units(),
    target: initial.units(),
    carry: 0.0,
    rest: smoothing.rest,
  }
}

///|
pub fn StepSmoother::current(self : StepSmoother) -> StepQ32 {
  StepQ32::of_units(self.current)
}

///|
pub fn StepSmoother::target(self : StepSmoother) -> StepQ32 {
  StepQ32::of_units(self.target)
}

///|
/// Jump to `step` and rest there.
pub fn StepSmoother::reset(self : StepSmoother, step : StepQ32) -> Unit {
  self.current = step.units()
  self.target = step.units()
  self.carry = 0.0
}

///|
/// Glide from the present step toward `step`. Steps are folded, so a glide
/// between steps of opposite sign passes through zero, as in `dsp`.
pub fn StepSmoother::set_target(self : StepSmoother, step : StepQ32) -> Unit {
  self.target = step.units()
  self.carry = 0.0
}

///|
pub fn StepSmoother::tick(self : StepSmoother) -> StepQ32 {
  let current = self.current
  let target = self.target
  guard current != target else { return StepQ32::of_units(current) }
  let difference = target - current
  // The difference wraps beyond half a turn per sample; its sign then
  // disagrees with the order of the two, and it is taken in `Float`.
  let wrapped = (difference < 0) != (target < current)
  let distance = if wrapped {
    Float::from_int(target) - Float::from_int(current)
  } else {
    Float::from_int(difference)
  }
  let delta = self.rest * distance + self.carry
  // A move at least as long as the binary32 distance lands. Monotone
  // rounding makes that also hold when the distance rounds short of the
  // true difference: a whole move as long as the difference is already as
  // long as its rounding.
  if delta.abs() >= distance.abs() {
    self.current = target
    self.carry = 0.0
  } else if wrapped {
    // Past half a turn the move may be shifted by a whole turn; the fraction
    // is the move's own, nonzero only below 2²³ units.
    self.current = current + whole_units(delta)
    self.carry = delta - delta.trunc()
  } else {
    // Shorter than the distance, so within Int range.
    let units = delta.to_int()
    self.current = current + units
    self.carry = delta - Float::from_int(units)
  }
  StepQ32::of_units(self.current)
}

///|
/// `distance` units, |distance| < 2³², truncated toward zero, modulo 2³².
/// Past half a turn it is shifted by a whole turn first, exactly in binary32.
fn whole_units(distance : Float) -> Int32 {
  let distance = if distance >= 2147483648.0 {
    distance - 4294967296.0
  } else if distance < -2147483648.0 {
    distance + 4294967296.0
  } else {
    distance
  }
  distance.to_int()
}
