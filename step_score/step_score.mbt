///|
/// The maximum total number of slots in a step score, including rests.
pub const MAX_STEPS : Int32 = 64

///|
pub suberror InvalidStepCount

///|
/// A drum grid with an effective transport tempo and the same number of
/// subdivisions in each cycle. A slot carries one trigger or a rest, not a
/// note length or automation.
pub struct StepScore {
  priv tempo : @transport.Tempo
  priv drums : Array[@sound.Drum?]
  priv cycles : Int32
  priv steps_per_cycle : Int32
}

///|
/// Snapshot the slots of a one-cycle drum grid.
pub fn StepScore::StepScore(
  tempo : @transport.Tempo,
  drums : ArrayView[@sound.Drum?],
) -> StepScore raise InvalidStepCount {
  StepScore::over_cycles(tempo, drums, cycles=1)
}

///|
/// Snapshot the slots of a drum grid. The positive cycle count must divide
/// the total slot count so every cycle has the same subdivision.
pub fn StepScore::over_cycles(
  tempo : @transport.Tempo,
  drums : ArrayView[@sound.Drum?],
  cycles~ : Int32,
) -> StepScore raise InvalidStepCount {
  let count = drums.length()
  guard count >= 1 && count <= MAX_STEPS && cycles > 0 && count % cycles == 0 else {
    raise InvalidStepCount
  }
  { tempo, drums: drums.to_owned(), cycles, steps_per_cycle: count / cycles, }
}

///|
pub fn StepScore::tempo(self : StepScore) -> @transport.Tempo {
  self.tempo
}

///|
pub fn StepScore::cycles(self : StepScore) -> Int32 {
  self.cycles
}

///|
pub fn StepScore::steps_per_cycle(self : StepScore) -> Int32 {
  self.steps_per_cycle
}

///|
pub fn StepScore::drums(self : StepScore) -> ArrayView[@sound.Drum?] {
  self.drums[:]
}

///|
/// Make an independent, editable step table before playback.
pub fn StepScore::to_steps(self : StepScore) -> @transport.Steps[@sound.Drum] {
  // The constructor already validated a positive, evenly divided grid
  // within the transport's larger step-count limit.
  try! @transport.Steps::over_cycles(self.drums[:], cycles=self.cycles)
}
