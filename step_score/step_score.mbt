///|
/// The maximum total number of slots in a step score, including rests.
pub const MAX_STEPS : Int32 = 64

///|
/// A transport layout within a step score's total slot limit.
pub struct GridShape {
  priv layout : @transport.StepLayout
}

///|
pub fn GridShape::GridShape(
  steps_per_cycle~ : Int32,
  cycles~ : Int32,
) -> GridShape raise @transport.StepLayoutError {
  let layout = @transport.StepLayout(
    steps_per_cycle~,
    cycles~,
    max_slots=MAX_STEPS,
  )
  { layout, }
}

///|
pub fn GridShape::slot_count(self : GridShape) -> Int32 {
  self.layout.slot_count()
}

///|
pub fn GridShape::cycles(self : GridShape) -> @time.CycleCount {
  self.layout.cycles
}

///|
pub fn GridShape::steps_per_cycle(self : GridShape) -> Int32 {
  self.layout.steps_per_cycle
}

///|
/// A drum grid with an effective transport tempo and the same number of
/// subdivisions in each cycle. A slot carries one trigger or a rest, not a
/// note length or automation.
pub struct StepScore {
  priv tempo : @transport.Tempo
  priv drums : Array[@sound.Drum?]
  priv shape : GridShape
}

///|
/// Snapshot a table whose slots divide evenly into the requested cycles.
pub fn StepScore::StepScore(
  tempo : @transport.Tempo,
  drums : ArrayView[@sound.Drum?],
  cycles~ : Int32,
) -> StepScore raise @transport.StepLayoutError {
  let layout = @transport.StepLayout::from_slots(
    drums.length(),
    cycles~,
    max_slots=MAX_STEPS,
  )
  { tempo, drums: drums.to_owned(), shape: { layout, }, }
}

///|
/// Fill a validated grid in slot order.
/// Propagate callback errors with their original type. A non-raising callback
/// keeps this call non-raising.
pub fn StepScore::from_grid(
  tempo : @transport.Tempo,
  shape : GridShape,
  drum_at : (Int32) -> @sound.Drum? raise?,
) -> StepScore raise? {
  { tempo, drums: Array::makei(shape.slot_count(), drum_at), shape, }
}

///|
pub fn StepScore::tempo(self : StepScore) -> @transport.Tempo {
  self.tempo
}

///|
pub fn StepScore::shape(self : StepScore) -> GridShape {
  self.shape
}

///|
pub fn StepScore::drums(self : StepScore) -> ArrayView[@sound.Drum?] {
  self.drums[:]
}

///|
/// Make an independent, editable step table before playback.
pub fn StepScore::to_steps(self : StepScore) -> @transport.Steps[@sound.Drum] {
  @transport.Steps::from_layout(self.shape.layout, i => self.drums[i])
}
