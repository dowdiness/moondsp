///|
/// A one-pole smoother's per-sample weight on the current value, checked once
/// when it is made: finite and in [0, 1). `SmoothingTime` already guarantees
/// this; carrying it as a type lets `tick` skip `is_finite` and the range
/// checks that `Smoothable for PhaseStep` repeats on every sample.
#valtype
pub struct Keep {
  priv keep : Double
}

///|
/// `exp(−1 / (seconds · sample_rate))`, as `SmoothingTime` computes it; 0 for
/// 0 seconds. `None` when it is not in [0, 1) (negative, NaN or infinite
/// seconds, or a constant too long to move at all).
pub fn Keep::of_seconds(seconds : Double, sample_rate : Double) -> Keep? {
  let keep = if seconds == 0.0 {
    0.0
  } else {
    @math.exp(-1.0 / (seconds * sample_rate))
  }
  guard keep >= 0.0 && keep < 1.0 else { return None }
  Some({ keep, })
}

///|
pub fn Keep::value(self : Keep) -> Double {
  self.keep
}

///|
/// `ParamSmoother[PhaseStep]` with the weight checked once (`Keep`) and the
/// weighted mean taken without `Smoothable::toward`'s checks. `tick` keeps
/// `ParamSmoother::tick`'s own rule: a step is kept only if it lands strictly
/// between the current value and the target, else the target is taken. So a
/// mean outside them, which `toward` would clamp to one of them, gives the
/// same result, and every value is the one `dsp` computes: only the
/// algorithm differs.
pub struct StepSmootherDouble {
  priv mut current : Double
  priv mut target : Double
  priv keep : Double
}

///|
/// `initial` is `PhaseStep::turns()`.
pub fn StepSmootherDouble::StepSmootherDouble(
  initial : Double,
  keep~ : Keep,
) -> StepSmootherDouble {
  { current: initial, target: initial, keep: keep.keep, }
}

///|
pub fn StepSmootherDouble::set_target(
  self : StepSmootherDouble,
  turns : Double,
) -> Unit {
  self.target = turns
}

///|
pub fn StepSmootherDouble::current(self : StepSmootherDouble) -> Double {
  self.current
}

///|
pub fn StepSmootherDouble::tick(self : StepSmootherDouble) -> Double {
  let current = self.current
  let target = self.target
  guard current != target else { return current }
  let keep = self.keep
  let next = keep * current + (1.0 - keep) * target
  self.current = if (current < next && next < target) ||
    (target < next && next < current) {
    next
  } else {
    target
  }
  self.current
}

///|
/// The same smoother on a Q0.32 step with a `Float` weight: the candidate.
/// Each tick moves `trunc(rest · (target − current))` units, `rest` being
/// `1 − keep` rounded once to `Float` from `Double`, so the time constant
/// keeps 2⁻²⁴ relative precision however close `keep` is to 1. The
/// difference is exact unless it exceeds half a turn per sample. A move
/// under one unit, or one that would reach or pass the target, ends the glide
/// on the target, as `dsp`'s rule does; that last jump is below `1 / rest` units, 2⁻³²·τ·sr
/// turns for a time constant τ (0.011 Hz at 20 ms and 48 kHz, 5.4 Hz at
/// 10 s), so this suits pitch glides, not slow sweeps.
pub struct StepSmootherQ32 {
  priv mut current : Int32
  priv mut target : Int32
  priv rest : Float
}

///|
pub fn StepSmootherQ32::StepSmootherQ32(
  initial : StepQ32,
  keep~ : Keep,
) -> StepSmootherQ32 {
  {
    current: initial.units(),
    target: initial.units(),
    rest: Float::from_double(1.0 - keep.keep),
  }
}

///|
pub fn StepSmootherQ32::set_target(
  self : StepSmootherQ32,
  step : StepQ32,
) -> Unit {
  self.target = step.units()
}

///|
pub fn StepSmootherQ32::current(self : StepSmootherQ32) -> StepQ32 {
  StepQ32::of_units(self.current)
}

///|
pub fn StepSmootherQ32::tick(self : StepSmootherQ32) -> StepQ32 {
  let current = self.current
  let target = self.target
  guard current != target else { return StepQ32::of_units(current) }
  let difference = target - current
  // The difference wraps only beyond half a turn per sample; then its sign
  // disagrees with the order of the two, and the move is taken in `Float`
  // from `current`, where it cannot saturate.
  let next = if (difference < 0) == (target < current) {
    current + (self.rest * Float::from_int(difference)).to_int()
  } else {
    let from = Float::from_int(current)
    (from + self.rest * (Float::from_int(target) - from)).to_int()
  }
  // `dsp`'s rule: keep a move only if it lands strictly between the two. A
  // distance rounded up with `rest` near 1 takes the target instead.
  self.current = if (current < next && next < target) ||
    (target < next && next < current) {
    next
  } else {
    target
  }
  StepQ32::of_units(self.current)
}
