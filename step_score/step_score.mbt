///|
/// The maximum total number of slots in a step score, including rests.
pub const MAX_STEPS : Int32 = 64

///|
/// A score divides each cycle into the same number of slots.
#derive(Eq, Debug)
pub(all) suberror GridError {
  InvalidCycleCount(Int32)
  InvalidSubdivision(Int32)
  InvalidSlotCount(Int32)
  UnevenSlotCount(Int32, Int32)
  SlotLimitExceeded(Int64, Int32)
}

///|
pub extend GridError with Eq::{equal, not_equal}

///|
pub extend GridError with Debug::{to_repr}

///|
/// A validated drum grid. Its total size fits in MAX_STEPS.
pub struct GridShape {
  steps_per_cycle : Int32
  cycles : @time.CycleCount
}

///|
fn checked_cycles(cycles : Int32) -> @time.CycleCount raise GridError {
  @time.CycleCount(cycles) catch {
    @time.NonPositiveCycleCount => raise InvalidCycleCount(cycles)
  }
}

///|
fn GridShape::checked(
  steps_per_cycle : Int32,
  cycles : @time.CycleCount,
) -> GridShape raise GridError {
  let slots = steps_per_cycle.to_int64() * cycles.count().to_int64()
  guard slots <= MAX_STEPS.to_int64() else {
    raise SlotLimitExceeded(slots, MAX_STEPS)
  }
  { steps_per_cycle, cycles, }
}

///|
pub fn GridShape::GridShape(
  steps_per_cycle~ : Int32,
  cycles~ : Int32,
) -> GridShape raise GridError {
  let cycles = checked_cycles(cycles)
  guard steps_per_cycle > 0 else { raise InvalidSubdivision(steps_per_cycle) }
  GridShape::checked(steps_per_cycle, cycles)
}

///|
fn GridShape::from_slots(
  slots : Int32,
  cycles : Int32,
) -> GridShape raise GridError {
  let cycle_count = checked_cycles(cycles)
  guard slots > 0 else { raise InvalidSlotCount(slots) }
  guard slots % cycles == 0 else { raise UnevenSlotCount(slots, cycles) }
  GridShape::checked(slots / cycles, cycle_count)
}

///|
pub fn GridShape::slot_count(self : GridShape) -> Int32 {
  self.steps_per_cycle * self.cycles.count()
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
) -> StepScore raise GridError {
  let shape = GridShape::from_slots(drums.length(), cycles)
  { tempo, drums: drums.to_owned(), shape, }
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
  // A validated grid has 1..64 slots and divides evenly into cycles.
  // Its reduced rate is steps_per_cycle / 1, also within transport bounds.
  try! @transport.Steps::over(self.drums[:], cycles=self.shape.cycles.count())
}
