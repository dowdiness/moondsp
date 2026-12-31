///|
#derive(Eq, Debug)
pub suberror NonPositiveCycleCount

///|
pub impl Show for NonPositiveCycleCount with fn output(_self, logger) {
  logger.write_string("cycle count must be positive")
}

///|
/// A positive whole number of musical cycles.
#valtype
#derive(Eq, Compare, Hash, Debug)
pub struct CycleCount {
  count : Int32
}

///|
pub fn CycleCount::CycleCount(
  count : Int32,
) -> CycleCount raise NonPositiveCycleCount {
  guard count > 0 else { raise NonPositiveCycleCount }
  { count, }
}

///|
pub fn CycleCount::to_rational(self : CycleCount) -> Rational {
  Rational::from_int(self.count)
}

///|
pub fn CycleCount::one() -> CycleCount {
  { count: 1, }
}

///|
/// All of `counts` one after the other. There must be one, and `Int32` must hold the total.
#internal(score_compilation)
pub fn CycleCount::total(counts : ArrayView[CycleCount]) -> CycleCount {
  let total = counts.fold(init=0L, (sum, next) => sum + next.count.to_int64())
  guard total <= 0x7fffffffL else { abort("too many cycles") }
  CycleCount(total.to_int()) catch {
    NonPositiveCycleCount => abort("no cycles")
  }
}

///|
pub impl Default for CycleCount with fn default() -> CycleCount {
  CycleCount::one()
}

///|
pub impl Show for CycleCount with fn output(self, logger) {
  Show::output(self.count, logger)
}
