///|
pub suberror NegativeCycleStart

///|
/// A non-empty contiguous window of whole cycles `[start, start + cycles)`
/// repeated from cycle 0 (`loopCycle(start, cycles?)`).
#valtype
#derive(Eq, Hash, Debug)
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
