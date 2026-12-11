///|
/// A one-pole time constant at a sample rate, checked once: the share of the
/// remaining distance covered each tick, `1 − exp(−1 / (seconds · rate))`,
/// in (0, 1].
#valtype
pub struct Smoothing {
  priv rest : Float
}

///|
/// The smoothing of `seconds` at `sample_rate` Hz; 0 seconds moves in one
/// tick. `None` when `seconds` is negative or not finite, or so long that
/// the share rounds to zero.
pub fn Smoothing::of_seconds(
  seconds : Double,
  sample_rate : Double,
) -> Smoothing? {
  guard seconds >= 0.0 && seconds * sample_rate < @double.infinity else {
    return None
  }
  // `expm1` keeps the share's precision when it is tiny.
  let rest = if seconds == 0.0 {
    1.0
  } else {
    -@math.expm1(-1.0 / (seconds * sample_rate))
  }
  let rest = Float::from_double(rest)
  guard rest > 0.0 else { return None }
  Some({ rest, })
}

///|
/// The share of the remaining distance covered each tick.
pub fn Smoothing::share(self : Smoothing) -> Float {
  self.rest
}

///|
/// A one-pole glide between Q0.32 phase steps. The step is an exact integer;
/// each tick moves it by the share of its exact distance to the target,
/// truncated to whole units, and carries the fraction to the next tick. So
/// the rounding of one tick is at most one binary32 rounding of that tick's
/// move, nothing stalls however slow the glide, and no fraction is lost. A
/// move that would reach the target takes it: every step lies between the
/// start and the target, the glide is monotone, and it ends on the target.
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
  // Within half a turn `to_int` saturates at most to the distance itself.
  let units = if wrapped { whole_units(delta) } else { delta.to_int() }
  // A move as long as the distance, or longer by rounding, lands.
  let lands = if wrapped {
    delta.abs() >= distance.abs()
  } else {
    (units >= difference) == (difference > 0)
  }
  if lands {
    self.current = target
    self.carry = 0.0
  } else {
    // Past half a turn a binary32 move is a whole number of units.
    self.current = current + units
    self.carry = if wrapped { 0.0 } else { delta - Float::from_int(units) }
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
