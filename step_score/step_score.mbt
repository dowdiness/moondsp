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
/// A validated step grid. Its total size fits in MAX_STEPS.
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
  let slots = steps_per_cycle.to_int64() * cycles.count.to_int64()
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
  self.steps_per_cycle * self.cycles.count
}

///|
/// A step grid with an effective transport tempo and the same number of
/// subdivisions in each cycle. A slot carries one sound to play at its root
/// pitch or a rest, not a note length or automation.
struct StepScore {
  tempo : @meter.Tempo
  sounds : Array[@palette.Sound?]
  shape : GridShape
}

///|
/// Snapshot a table whose slots divide evenly into the requested cycles.
pub fn StepScore::StepScore(
  tempo : @meter.Tempo,
  sounds : ArrayView[@palette.Sound?],
  cycles~ : Int32,
) -> StepScore raise GridError {
  let shape = GridShape::from_slots(sounds.length(), cycles)
  { tempo, sounds: sounds.to_owned(), shape, }
}

///|
/// Fill a validated grid in slot order.
/// Propagate callback errors with their original type. A non-raising callback
/// keeps this call non-raising.
pub fn StepScore::from_grid(
  tempo : @meter.Tempo,
  shape : GridShape,
  sound_at : (Int32) -> @palette.Sound? raise?,
) -> StepScore raise? {
  { tempo, sounds: Array::makei(shape.slot_count(), sound_at), shape, }
}

///|
pub fn StepScore::tempo(self : StepScore) -> @meter.Tempo {
  self.tempo
}

///|
pub fn StepScore::shape(self : StepScore) -> GridShape {
  self.shape
}

///|
pub fn StepScore::sounds(self : StepScore) -> ArrayView[@palette.Sound?] {
  self.sounds[:]
}
