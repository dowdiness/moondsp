///|
/// A value a `ParamSmoother` can glide. `toward(current, target, keep)` is
/// the weighted mean `keep · current + (1 − keep) · target`, with `keep` in
/// [0, 1]. A weighted mean lies between its two values, so an implementation
/// keeps its type's invariant without a check.
pub(open) trait Smoothable {
  fn toward(Self, Self, Double) -> Self
}

///|
pub impl Smoothable for PhaseStep with fn toward(current, target, keep) {
  { turns: keep * current.turns + (1.0 - keep) * target.turns, }
}

///|
/// One-pole smoother for click-free control changes. It holds values of a
/// type that keeps its own invariant (`PhaseStep`, or one of yours), so every
/// value it holds or returns is valid.
pub struct ParamSmoother[T] {
  priv mut current : T
  priv mut target : T
  priv keep : Double
}

///|
/// A smoother resting at `initial` that glides toward each new target with
/// time constant `smoothing_ms` (0 jumps at once).
pub fn[T] ParamSmoother::ParamSmoother(
  initial : T,
  smoothing_ms~ : Double,
  sample_rate~ : SampleRate,
) -> ParamSmoother[T] raise DspValueError {
  guard is_finite(smoothing_ms) && smoothing_ms >= 0.0 else {
    raise InvalidSmoothingTime(smoothing_ms)
  }
  let keep = if smoothing_ms == 0.0 {
    0.0
  } else {
    @math.exp(-1000.0 / (smoothing_ms * sample_rate.hz()))
  }
  { current: initial, target: initial, keep, }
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
/// Near the target, rounding stops a glide a few hundred ulps short: the
/// weighted mean returns the current value again. That is where the glide
/// ends, so the smoother takes the target exactly and rests, and a resting
/// smoother costs one comparison per sample.
pub fn[T : Smoothable + Eq] ParamSmoother::tick(self : ParamSmoother[T]) -> T {
  guard self.current != self.target else { return self.current }
  let next = Smoothable::toward(self.current, self.target, self.keep)
  self.current = if next == self.current { self.target } else { next }
  self.current
}
