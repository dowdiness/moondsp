///|
#derive(Eq, Debug)
pub struct Period {
  priv cycles : Rational
}

///|
pub const MAX_PERIOD : Int64 = 1024L

///|
pub fn Period::new(cycles : Rational) -> Period? {
  guard cycles.num > 0L else { return None }
  Some({ cycles, })
}

///|
pub fn Period::one() -> Period {
  { cycles: Rational::from_int(1), }
}

///|
pub fn Period::whole(count : CycleCount) -> Period {
  { cycles: Rational::from_int(count.count), }
}

///|
pub fn Period::cycles(self : Period) -> Rational {
  self.cycles
}

///|
pub fn Period::scale(self : Period) -> TimeScale {
  { factor: self.cycles, }
}

///|
fn Period::lcm(self : Period, other : Period) -> Period? {
  self.cycles.lcm(other.cycles).map(cycles => { cycles, })
}

///|
fn bounded_period(period : Period) -> Period? {
  if period.cycles > Rational(MAX_PERIOD, 1L) {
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
