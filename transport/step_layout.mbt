///|
pub const MAX_STEPS : Int32 = 65536

///|
#derive(Eq, Debug)
pub(all) suberror InvalidStepCount

///|
pub extend InvalidStepCount with Eq::{not_equal, equal}

///|
pub extend InvalidStepCount with @moonbitlang/core/debug.Debug::{to_repr}

///|
#derive(Eq, Debug)
pub(all) suberror StepLayoutError {
  InvalidCycleCount(Int32)
  InvalidSubdivision(Int32)
  InvalidSlotCount(Int32)
  UnevenSlotCount(Int32, Int32)
  SlotLimitExceeded(Int64, Int32)
}

///|
pub extend StepLayoutError with Eq::{not_equal, equal}

///|
pub extend StepLayoutError with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// The validated shape of a table of evenly spaced slots across whole cycles.
#valtype
pub struct StepLayout {
  cycles : @time.CycleCount
  steps_per_cycle : Int32
}

///|
/// Validate the shape before reserving any storage. A consumer may impose a
/// lower slot limit than the transport's.
pub fn StepLayout::StepLayout(
  steps_per_cycle~ : Int32,
  cycles~ : Int32,
  max_slots~ : Int32 = MAX_STEPS,
) -> StepLayout raise StepLayoutError {
  let cycle_count = parse_layout_cycles(cycles)
  guard steps_per_cycle > 0 else { raise InvalidSubdivision(steps_per_cycle) }
  step_layout(cycle_count, steps_per_cycle, max_slots)
}

///|
fn parse_layout_cycles(
  cycles : Int32,
) -> @time.CycleCount raise StepLayoutError {
  @time.CycleCount(cycles) catch {
    @time.NonPositiveCycleCount => raise InvalidCycleCount(cycles)
  }
}

///|
fn step_layout(
  cycles : @time.CycleCount,
  steps_per_cycle : Int32,
  max_slots : Int32,
) -> StepLayout raise StepLayoutError {
  let limit = max_slots.min(MAX_STEPS)
  let count = cycles.count().to_int64() * steps_per_cycle.to_int64()
  guard count <= limit.to_int64() else { raise SlotLimitExceeded(count, limit) }
  { cycles, steps_per_cycle, }
}

///|
/// Split an existing table length into equally sized cycles.
pub fn StepLayout::from_slots(
  slot_count : Int32,
  cycles~ : Int32,
  max_slots~ : Int32 = MAX_STEPS,
) -> StepLayout raise StepLayoutError {
  let cycle_count = parse_layout_cycles(cycles)
  let cycles = cycle_count.count()
  guard slot_count > 0 else { raise InvalidSlotCount(slot_count) }
  guard slot_count % cycles == 0 else {
    raise UnevenSlotCount(slot_count, cycles)
  }
  step_layout(cycle_count, slot_count / cycles, max_slots)
}

///|
pub fn StepLayout::slot_count(self : StepLayout) -> Int32 {
  self.cycles.count() * self.steps_per_cycle
}
