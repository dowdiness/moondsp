///|
/// A one-pole time constant at a sample rate, checked once: the share of the
/// remaining distance covered each tick, `1 − exp(−1 / (seconds · rate))`,
/// from 2⁻²⁴ to 1.
#valtype
pub struct Smoothing {
  priv rest : Float
}

///|
/// The smallest share: a carry in [1/2, 1) still moves by it in binary32,
/// so a glide's last unit arrives. About 349.5 s at 48 kHz.
const MIN_SHARE : Float = 5.9604644775390625e-8

///|
/// The smoothing of `seconds` at `sample_rate` Hz; 0 seconds moves in one
/// tick. `None` when `seconds` is negative or not finite, `sample_rate` is
/// not positive, or the share is below 2⁻²⁴.
pub fn Smoothing::of_seconds(
  seconds : Double,
  sample_rate : Double,
) -> Smoothing? {
  guard seconds >= 0.0 &&
    sample_rate > 0.0 &&
    seconds * sample_rate < @double.infinity else {
    return None
  }
  // `expm1` keeps the share's precision when it is tiny.
  let rest = if seconds == 0.0 {
    1.0
  } else {
    -@math.expm1(-1.0 / (seconds * sample_rate))
  }
  let rest = Float::from_double(rest)
  guard rest >= MIN_SHARE else { return None }
  Some({ rest, })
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
/// glide stalls. A move that reaches the target, exactly or within the
/// rounding of the distance, takes it: every step lies between the start
/// and the target, the glide is monotone, and it ends on the target.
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
  // Within half a turn `to_int` saturates at most to the distance, which
  // lands.
  let units = if wrapped { whole_units(delta) } else { delta.to_int() }
  // A move as long as the distance lands, also when it falls short only by
  // the rounding of the distance itself.
  let lands = delta.abs() >= distance.abs() ||
    (!wrapped && (units >= difference) == (difference > 0))
  if lands {
    self.current = target
    self.carry = 0.0
  } else {
    self.current = current + units
    // Past half a turn `units` may be shifted by a whole turn; the fraction
    // is the move's own, nonzero only below 2²³ units.
    self.carry = if wrapped {
      delta - delta.trunc()
    } else {
      delta - Float::from_int(units)
    }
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
