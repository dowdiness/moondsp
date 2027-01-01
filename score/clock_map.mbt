///|
/// How an operation changes after how many cycles its pattern repeats.
#internal(score_compilation)
pub(all) enum ClockMap {
  /// It plays as many times as fast.
  Scale(@pattern.TimeScale)
  /// It does something of its own every so many cycles.
  WholeCycles(Int32)
  /// It repeats so many cycles, whatever it is of.
  FixedCycles(Int32)
}

///|
/// The cycles after which it repeats, if what it is of repeats after `period`. `None` says
/// that no number is small enough to be exact.
#internal(score_compilation)
pub fn ClockMap::apply(
  self : ClockMap,
  period : @time.Rational?,
) -> @time.Rational? {
  match (self, period) {
    (FixedCycles(n), _) => Some(@time.Rational::from_int(n))
    (_, None) => None
    (Scale(rate), Some(p)) =>
      Some(p.div_checked(rate.factor)) catch {
        _ => None
      }
    (WholeCycles(n), Some(p)) =>
      Some(p.lcm(@time.Rational::from_int(n))) catch {
        _ => None
      }
  }
}

///|
/// The cycles after which two patterns repeat together. `None` is as in `ClockMap::apply`.
#internal(score_compilation)
pub fn common_period(
  a : @time.Rational?,
  b : @time.Rational?,
) -> @time.Rational? {
  if a == b {
    return a
  }
  a.bind(x => b.bind(y => Some(x.lcm(y)) catch { _ => None }))
}
