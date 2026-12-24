///|
pub suberror NonPositiveCycleCount

///|
/// A positive whole number of musical cycles.
#valtype
#derive(Eq, Hash, Debug)
pub struct CycleCount {
  priv count : Int32
}

///|
pub fn CycleCount::CycleCount(
  count : Int32,
) -> CycleCount raise NonPositiveCycleCount {
  guard count > 0 else { raise NonPositiveCycleCount }
  { count, }
}

///|
pub fn CycleCount::count(self : CycleCount) -> Int32 {
  self.count
}

///|
pub fn CycleCount::to_rational(self : CycleCount) -> Rational {
  Rational::from_int(self.count)
}

///|
pub fn CycleCount::one() -> CycleCount {
  { count: 1, }
}
