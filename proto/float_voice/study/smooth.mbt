///|
/// The pre-C2 `ParamSmoother[PhaseStep]` behavior with the weight checked
/// once, when it is made, and the weighted mean taken without
/// `Smoothable::toward`'s checks. `tick` keeps the pre-C2 smoother's rule: a
/// step is kept only if it lands strictly between the current value and the
/// target, else the target is taken. A mean outside the two, which the old
/// `toward` would clamp to one of them, gives the same result.
pub struct StepSmootherDouble {
  priv mut current : Double
  priv mut target : Double
  priv keep : Double
}

///|
/// `initial` is the pre-C2 `PhaseStep::turns()`; the weight is
/// `SmoothingTime`'s, `exp(−1 / (seconds · sample_rate))`, or 0 for 0
/// seconds.
pub fn StepSmootherDouble::StepSmootherDouble(
  initial : Double,
  seconds~ : Double,
  sample_rate~ : Double,
) -> StepSmootherDouble {
  let keep = if seconds == 0.0 {
    0.0
  } else {
    @math.exp(-1.0 / (seconds * sample_rate))
  }
  guard keep < 1.0 else { abort("not a smoothing time") }
  { current: initial, target: initial, keep, }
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
