///|
/// A one-pole time constant at a sample rate, checked once: the share of the
/// remaining distance a glide covers each sample,
/// `1 − exp(−1 / (seconds · sample_rate))`, from 2⁻²⁴ to 1 (ADR-0044
/// decision 5). 0 seconds moves in one sample.
#valtype
pub struct SmoothingTime {
  priv share : Float
}

///|
/// The smallest share accepted, 2⁻²⁴: a carry in [1/2, 1) then gains at
/// least one binary32 step a sample, so a glide's last unit arrives. A time
/// constant of about 349.5 s at 48 kHz. The bound is conservative: a carry
/// stalls only from a share of 2⁻²⁵ (about 699 s), half a step, down.
const MIN_SHARE : Float = 5.9604644775390625e-8

///|
pub fn SmoothingTime::seconds(
  seconds : Double,
  sample_rate : SampleRate,
) -> SmoothingTime raise DspValueError {
  guard smoothing_time(seconds, sample_rate) is Some(time) else {
    raise InvalidSmoothingTime(seconds)
  }
  time
}

///|
/// `SmoothingTime::seconds(seconds, sample_rate)` for `seconds` known to be a
/// smoothing time, without raising; aborts otherwise.
pub fn SmoothingTime::assume_valid_seconds(
  seconds : Double,
  sample_rate : SampleRate,
) -> SmoothingTime {
  guard smoothing_time(seconds, sample_rate) is Some(time) else {
    abort("not a smoothing time")
  }
  time
}

///|
/// The share of the remaining distance covered each sample.
pub fn SmoothingTime::share(self : SmoothingTime) -> Float {
  self.share
}

///|
/// `None` for a negative or non-finite time, or one whose share is below
/// 2⁻²⁴ (a time whose product with the rate overflows has a share of 0).
fn smoothing_time(seconds : Double, sample_rate : SampleRate) -> SmoothingTime? {
  // `expm1` keeps the share's precision when it is tiny.
  let share = if seconds == 0.0 {
    1.0
  } else {
    -@math.expm1(-1.0 / (seconds * sample_rate.hz()))
  }
  let share = Float::from_double(share)
  guard share >= MIN_SHARE else { return None }
  Some({ share, })
}

///|
/// A one-pole glide between phase steps (ADR-0044 decision 5). The step is
/// an exact Q0.32 integer; each sample moves it by the share of its distance
/// to the target plus the carried fraction, truncated to whole units, and
/// carries what is left. A sample rounds the distance (beyond 2²⁴ units),
/// the product and the sum in binary32. With a share of at least 2⁻²⁴ the
/// carry always grows, so no glide stalls. A move at least as long as the
/// binary32 distance takes the target, which also covers a distance that
/// rounds short: every step lies between the start and the target, the
/// glide is monotone, and it ends on the target.
pub struct StepSmoother {
  priv mut current : Int32
  priv mut target : Int32
  priv mut carry : Float
  priv share : Float
}

///|
/// A glide resting at `initial` that moves toward each new target.
pub fn StepSmoother::StepSmoother(
  initial : PhaseStep,
  smoothing~ : SmoothingTime,
) -> StepSmoother {
  {
    current: initial.units,
    target: initial.units,
    carry: 0.0,
    share: smoothing.share,
  }
}

///|
/// The present step.
pub fn StepSmoother::current(self : StepSmoother) -> PhaseStep {
  { units: self.current, }
}

///|
/// The step the glide moves toward.
pub fn StepSmoother::target(self : StepSmoother) -> PhaseStep {
  { units: self.target, }
}

///|
/// Jump to `step` and rest there.
pub fn StepSmoother::reset(self : StepSmoother, step : PhaseStep) -> Unit {
  self.current = step.units
  self.target = step.units
  self.carry = 0.0
}

///|
/// Glide from the present step toward `step`. Steps are folded, so a glide
/// between steps of opposite sign passes through 0 Hz. The target it
/// already has changes nothing: a glide given its target again every block
/// keeps its carried fraction, so its last units still arrive.
pub fn StepSmoother::set_target(self : StepSmoother, step : PhaseStep) -> Unit {
  guard step.units != self.target else { return }
  self.target = step.units
  self.carry = 0.0
}

///|
/// Advance the glide by one sample and return its step.
pub fn StepSmoother::tick(self : StepSmoother) -> PhaseStep {
  let current = self.current
  let target = self.target
  guard current != target else { return { units: current, } }
  let difference = target - current
  // The difference wraps beyond half a turn per sample; its sign then
  // disagrees with the order of the two, and it is taken in `Float`.
  let wrapped = (difference < 0) != (target < current)
  let distance = if wrapped {
    Float::from_int(target) - Float::from_int(current)
  } else {
    Float::from_int(difference)
  }
  let delta = self.share * distance + self.carry
  // A move at least as long as the binary32 distance lands. Monotone
  // rounding makes that also hold when the distance rounds short of the
  // true difference: a whole move as long as the difference is already as
  // long as its rounding. When it rounds long (by up to 256 units, a
  // wrapped distance near 2³²), a move shorter than it is at most its
  // predecessor on the binary32 grid, which is not past the difference.
  if delta.abs() >= distance.abs() {
    self.current = target
    self.carry = 0.0
  } else if wrapped {
    // Past half a turn the move may be shifted by a whole turn; the fraction
    // is the move's own, nonzero only below 2²³ units.
    self.current = current + whole_units(delta)
    self.carry = delta - delta.trunc()
  } else {
    // Shorter than a distance of at most 2³¹ units, so within `Int`.
    let units = in_range_int(delta)
    self.current = current + units
    self.carry = delta - Float::from_int(units)
  }
  { units: self.current, }
}

///|
/// `distance` units, |distance| < 2³², truncated toward zero, modulo 2³².
/// Past half a turn it is shifted by a whole turn first, exactly in
/// binary32, into [-2³¹, 2³¹).
fn whole_units(distance : Float) -> Int32 {
  let distance = if distance >= 2147483648.0 {
    distance - 4294967296.0
  } else if distance < -2147483648.0 {
    distance + 4294967296.0
  } else {
    distance
  }
  in_range_int(distance)
}
