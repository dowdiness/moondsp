///|
#derive(Eq, Debug)
pub suberror NegativeCycleStart

///|
pub impl Show for NegativeCycleStart with fn output(_self, logger) {
  logger.write_string("cycle loop start must be non-negative")
}

///|
/// A non-empty contiguous window of whole cycles `[start, start + cycles)`
/// repeated from cycle 0 (`loopCycle(start, cycles?)`).
#valtype
#derive(Eq, Compare, Hash, Debug)
pub struct CycleLoop {
  start : Int32
  cycles : CycleCount
}

///|
pub fn CycleLoop::CycleLoop(
  start : Int32,
  cycles~ : CycleCount = CycleCount::one(),
) -> CycleLoop raise NegativeCycleStart {
  guard start >= 0 else { raise NegativeCycleStart }
  { start, cycles, }
}

///|
pub fn CycleLoop::end(self : CycleLoop) -> Int32 {
  self.start + self.cycles.count
}

///|
pub fn CycleLoop::to_span(self : CycleLoop) -> Span {
  Span(
    Rational::from_int(self.start),
    Rational::from_int64(self.start.to_int64() + self.cycles.count.to_int64()),
  )
}

///|
pub impl Show for CycleLoop with fn output(self, logger) {
  Show::output(self.to_span(), logger)
}
