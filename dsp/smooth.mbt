///|
/// A value a `ParamSmoother` or `ParamRamp` can move.
/// `toward(current, target, keep)` is the weighted mean
/// `keep · current + (1 − keep) · target`, with `keep` in [0, 1]. A weighted
/// mean lies between its two values, so an implementation keeps its type's
/// invariant without a check.
pub(open) trait Smoothable {
  fn toward(Self, Self, Double) -> Self
}

///|
pub impl Smoothable for PhaseStep with fn toward(current, target, keep) {
  {
    units: units_toward(current.units.to_int64(), target.units.to_int64(), keep).to_int(),
  }
}

///|
/// `Smoothable::toward` for a value held as whole units below 2⁵³ in
/// magnitude: the mean of `from` and `to` rounded to a whole unit toward
/// `to`, so it stays between the two. A mean that rounds back to `from`
/// returns it: `ParamSmoother::tick` then takes the target, and `ParamRamp`
/// lands there when its count ends.
fn units_toward(from : Int64, to : Int64, keep : Double) -> Int64 {
  if !is_finite(keep) || keep <= 0.0 {
    return to
  }
  if keep >= 1.0 {
    return from
  }
  let low = from.to_double()
  let high = to.to_double()
  let raw = keep * low + (1.0 - keep) * high
  if to > from {
    @math.ceil(raw).min(high).max(low).to_int64()
  } else {
    @math.floor(raw).max(high).min(low).to_int64()
  }
}

///|
/// One-pole smoother for click-free control changes. It holds values of a
/// type that keeps its own invariant (`PhaseStep`, `PulseWidth`, or one of
/// yours), so every value it holds or returns is valid.
pub struct ParamSmoother[T] {
  priv mut current : T
  priv mut target : T
  priv keep : Double
}

///|
/// A one-pole time constant at a sample rate, held as the share of the
/// distance to the target that each sample keeps.
#valtype
pub struct SmoothingTime {
  priv keep : Double
}

///|
pub fn SmoothingTime::SmoothingTime(
  seconds : Double,
  sample_rate : SampleRate,
) -> SmoothingTime raise DspValueError {
  guard smoothing_time(seconds, sample_rate) is Some(time) else {
    raise InvalidSmoothingTime(seconds)
  }
  time
}

///|
/// `SmoothingTime(seconds, sample_rate)` for `seconds` known to be a
/// smoothing time, without raising; aborts otherwise.
pub fn SmoothingTime::from_valid(
  seconds : Double,
  sample_rate : SampleRate,
) -> SmoothingTime {
  guard smoothing_time(seconds, sample_rate) is Some(time) else {
    abort("not a smoothing time")
  }
  time
}

///|
fn smoothing_time(seconds : Double, sample_rate : SampleRate) -> SmoothingTime? {
  let keep = if seconds == 0.0 {
    0.0
  } else {
    @math.exp(-1.0 / (seconds * sample_rate.hz()))
  }
  guard keep < 1.0 else { return None }
  Some({ keep, })
}

///|
/// A smoother resting at `initial` that glides toward each new target.
pub fn[T] ParamSmoother::ParamSmoother(
  initial : T,
  smoothing~ : SmoothingTime,
) -> ParamSmoother[T] {
  { current: initial, target: initial, keep: smoothing.keep, }
}

///|
/// The current smoothed value.
pub fn[T] ParamSmoother::current(self : ParamSmoother[T]) -> T {
  self.current
}

///|
/// The value the smoother glides toward.
pub fn[T] ParamSmoother::target(self : ParamSmoother[T]) -> T {
  self.target
}

///|
/// Jump to `value` at once and rest there.
pub fn[T] ParamSmoother::reset(self : ParamSmoother[T], value : T) -> Unit {
  self.current = value
  self.target = value
}

///|
/// Glide toward `value` from now on.
pub fn[T] ParamSmoother::set_target(self : ParamSmoother[T], value : T) -> Unit {
  self.target = value
}

///|
/// Advance the smoother by one sample and return its value.
///
/// A step is kept only if it lands strictly between the current value and
/// the target. Otherwise rounding has ended the glide (the weighted mean
/// returned the current value, or overshot), and the smoother takes the
/// target exactly. Every kept step moves strictly toward the target over a
/// finite set of values, so every glide ends on its target, and a resting
/// smoother costs one comparison per sample.
pub fn[T : Smoothable + Compare] ParamSmoother::tick(
  self : ParamSmoother[T],
) -> T {
  let current = self.current
  let target = self.target
  guard current != target else { return current }
  let next = Smoothable::toward(current, target, self.keep)
  self.current = if (current < next && next < target) ||
    (target < next && next < current) {
    next
  } else {
    target
  }
  self.current
}
