///|
#derive(Eq, Debug)
pub(all) suberror InvalidPeriod {
  InvalidPeriod(@time.Rational)
}

///|
#valtype
#derive(Eq, Hash, Debug)
pub struct Period {
  cycles : @time.Rational
}

///|
pub const MAX_PERIOD : Int64 = 10000000L

///|
pub fn Period::Period(cycles : @time.Rational) -> Period raise InvalidPeriod {
  guard cycles.numerator > 0L else { raise InvalidPeriod(cycles) }
  { cycles, }
}

///|
pub fn Period::one() -> Period {
  { cycles: @time.Rational::from_int(1), }
}

///|
pub fn Period::whole(count : @time.CycleCount) -> Period {
  { cycles: count.to_rational(), }
}

///|
/// The fewest whole cycles that hold whole periods: `p` for `p/q`.
pub fn Period::whole_cycles(self : Period) -> @time.Rational {
  @time.Rational::from_int64(self.cycles.numerator)
}

///|
pub fn Period::scale(self : Period) -> TimeScale {
  { factor: self.cycles, }
}

///|
pub fn Period::lcm(self : Period, other : Period) -> Period? {
  Some({ cycles: self.cycles.lcm(other.cycles), }) catch {
    _ => None
  }
}

///|
/// Period after speeding time by `scale` (dividing cycle length by `scale`).
pub fn Period::scaled_by(self : Period, scale : TimeScale) -> Period? {
  let scaled = self.cycles.div_checked(scale.factor) catch { _ => return None }
  Some(Period(scaled)) catch {
    _ => None
  }
}

///|
/// The period of a part that plays `cycles` of its own in each `lap`: it is over when both
/// the part and the laps are.
#internal(score_compilation)
pub fn Period::in_turn(
  self : Period,
  cycles : @time.CycleCount,
  lap~ : @time.CycleCount,
) -> Period? {
  let laps = self
    .scaled_by(TimeScale::whole(cycles))
    .bind(p => p.lcm(Period::one()))
  laps.bind(p => p.scaled_by(TimeScale::whole(lap).inverse()))
}

///|
fn bounded_period(period : Period) -> Period? {
  if period.cycles > @time.Rational(MAX_PERIOD, 1L) {
    None
  } else {
    Some(period)
  }
}

///|
fn periods_lcm(periods : Iter[Period?]) -> Period? {
  let mut result : Period? = None
  for period in periods {
    guard period is Some(p) else { return None }
    result = match result {
      None => Some(p)
      Some(common) => common.lcm(p)
    }
    guard result is Some(_) else { return None }
  }
  result
}
