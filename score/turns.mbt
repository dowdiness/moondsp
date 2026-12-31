///|
/// Parts that play in turn, each for some of its own cycles. When its turn comes again, a
/// part goes on where it stopped.
#internal(score_compilation)
pub struct Turns[A] {
  parts : ReadOnlyArray[A]
  /// How many cycles the turn of each part lasts.
  cycles : ReadOnlyArray[@time.CycleCount]
  /// How many all of them last together.
  lap : @time.CycleCount
}

///|
/// There must be a part, and `Int32` must hold the length of a lap.
#internal(score_compilation)
pub fn[A] Turns::Turns(parts : Array[(A, @time.CycleCount)]) -> Turns[A] {
  let lap = parts.fold(init=0L, (sum, part) => sum + part.1.count.to_int64())
  guard lap <= 0x7fffffffL else { abort("a lap is too long") }
  {
    parts: ReadOnlyArray::from_iter(parts.iter().map(part => part.0)),
    cycles: ReadOnlyArray::from_iter(parts.iter().map(part => part.1)),
    lap: @time.CycleCount(lap.to_int()) catch {
      NonPositiveCycleCount => abort("turns without a part")
    },
  }
}

///|
#internal(score_compilation)
pub fn[A, B] Turns::map(
  self : Turns[A],
  f : (A) -> B raise?,
) -> Turns[B] raise? {
  { parts: self.parts.map(f), cycles: self.cycles, lap: self.lap, }
}

///|
/// The lengths of the turns, as in "3:1".
#internal(score_compilation)
pub fn[A] Turns::lengths(self : Turns[A]) -> String {
  self.cycles.iter().map(cycles => "\{cycles}").join(":")
}

///|
/// What they mean in terms of the other structures: a sequence slowed to the length of a
/// lap, with each part as much faster as its turn is longer.
fn[N] Turns::as_steps(
  self : Turns[N],
  combine : (PatternStructure[N]) -> N raise?,
) -> PatternStructure[N] raise? {
  let slots : Array[(N, @pattern.SlotWeight)] = []
  for i, part in self.parts {
    let cycles = self.cycles[i]
    let part = if cycles == @time.CycleCount::one() {
      part
    } else {
      combine(Fast(part, @pattern.TimeScale::whole(cycles)))
    }
    slots.push((part, @pattern.SlotWeight::of_cycles(cycles)))
  }
  let steps = @pattern.WeightedSlots::of(slots[0], slots[1:])
  Slow(combine(Weighted(steps)), @pattern.TimeScale::whole(self.lap))
}
