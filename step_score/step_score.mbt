///|
/// The maximum total number of slots in a step score, including rests.
pub const MAX_STEPS : Int32 = 64

///|
pub suberror InvalidStepCount

///|
/// A transport layout within a step score's total slot limit.
pub struct GridShape {
  priv layout : @transport.StepLayout
}

///|
pub fn GridShape::GridShape(
  steps_per_cycle~ : Int32,
  cycles~ : Int32,
) -> GridShape raise InvalidStepCount {
  let layout = @transport.StepLayout(
    steps_per_cycle~,
    cycles~,
    max_slots=MAX_STEPS,
  ) catch {
    _ => raise InvalidStepCount
  }
  { layout, }
}

///|
pub fn GridShape::slot_count(self : GridShape) -> Int32 {
  self.layout.slot_count()
}

///|
/// A drum grid with an effective transport tempo and the same number of
/// subdivisions in each cycle. A slot carries one trigger or a rest, not a
/// note length or automation.
pub struct StepScore {
  priv tempo : @transport.Tempo
  priv drums : Array[@sound.Drum?]
  priv layout : @transport.StepLayout
}

///|
/// Snapshot a table whose slots divide evenly into the requested cycles.
pub fn StepScore::StepScore(
  tempo : @transport.Tempo,
  drums : ArrayView[@sound.Drum?],
  cycles~ : Int32 = 1,
) -> StepScore raise InvalidStepCount {
  let layout = @transport.StepLayout::from_slots(
    drums.length(),
    cycles~,
    max_slots=MAX_STEPS,
  ) catch {
    _ => raise InvalidStepCount
  }
  { tempo, drums: drums.to_owned(), layout, }
}

///|
/// Fill a validated grid in slot order.
pub fn StepScore::from_grid(
  tempo : @transport.Tempo,
  shape : GridShape,
  drum_at : (Int32) -> @sound.Drum?,
) -> StepScore {
  {
    tempo,
    drums: Array::makei(shape.slot_count(), drum_at),
    layout: shape.layout,
  }
}

///|
pub fn StepScore::tempo(self : StepScore) -> @transport.Tempo {
  self.tempo
}

///|
pub fn StepScore::cycles(self : StepScore) -> Int32 {
  self.layout.cycles
}

///|
pub fn StepScore::steps_per_cycle(self : StepScore) -> Int32 {
  self.layout.steps_per_cycle
}

///|
pub fn StepScore::drums(self : StepScore) -> ArrayView[@sound.Drum?] {
  self.drums[:]
}

///|
/// Make an independent, editable step table before playback.
pub fn StepScore::to_steps(self : StepScore) -> @transport.Steps[@sound.Drum] {
  @transport.Steps::from_layout(self.layout, i => self.drums[i])
}
