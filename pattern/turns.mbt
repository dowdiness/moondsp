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
  let cycles = parts.map(part => part.1)
  {
    parts: ReadOnlyArray::from_iter(parts.iter().map(part => part.0)),
    cycles: ReadOnlyArray::from_array(cycles),
    lap: @time.CycleCount::total(cycles),
  }
}

///|
#internal(score_compilation)
pub fn[A, B] Turns::map(
  self : Turns[A],
  f : (A) -> B raise?,
) -> Turns[B] raise? {
  self.mapi((_, part) => f(part))
}

///|
#internal(score_compilation)
pub fn[A, B] Turns::mapi(
  self : Turns[A],
  f : (Int32, A) -> B raise?,
) -> Turns[B] raise? {
  { parts: self.parts.mapi(f), cycles: self.cycles, lap: self.lap, }
}

///|
/// The lengths of the turns, as in "3:1".
#internal(score_compilation)
pub fn[A] Turns::lengths(self : Turns[A]) -> String {
  self.cycles.iter().map(cycles => "\{cycles}").join(":")
}

///|
/// Each part with the cycles of its turn.
#internal(score_compilation)
pub fn[A, B] Turns::with_cycles(
  self : Turns[A],
  f : (A, @time.CycleCount) -> B,
) -> Array[B] {
  Array::makei(self.parts.length(), i => f(self.parts[i], self.cycles[i]))
}

///|
/// After how many cycles all of it repeats, given that of each part.
#internal(score_compilation)
pub fn Turns::cycles_to_repeat(
  self : Turns[@time.Rational?],
) -> @time.Rational? {
  let periods = self.with_cycles((part, cycles) => {
    part.bind(own => Period::{ cycles: own, }.in_turn(cycles, lap=self.lap))
  })
  periods_lcm(periods.iter()).map(period => period.cycles)
}
