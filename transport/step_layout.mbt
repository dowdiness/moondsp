///|
pub const MAX_STEPS : Int32 = 65536

///|
/// An invalid timing or storage request. Lengths include rests.
/// InvalidRate carries the original numerator and denominator.
/// LoopTooLong carries the loop length and the requested storage capacity.
#non_exhaustive
#derive(Eq, Debug)
pub(all) suberror StepLayoutError {
  InvalidRate(Int32, Int32)
  InvalidLoopLength(Int64)
  InvalidCapacity(Int32)
  LoopTooLong(Int32, Int32)
}

///|
pub extend StepLayoutError with Eq::{not_equal, equal}

///|
pub extend StepLayoutError with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// How many steps repeat and how fast they advance on the shared clock.
#valtype
#derive(Eq, Debug)
pub struct StepLayout {
  loop_length : Int32
  step_rate : StepRate
}

///|
pub extend StepLayout with Eq::{equal, not_equal}

///|
pub extend StepLayout with @moonbitlang/core/debug.Debug::{to_repr}

///|
fn checked_length(length : Int64) -> Int32 raise StepLayoutError {
  guard length > 0L && length <= MAX_STEPS.to_int64() else {
    raise InvalidLoopLength(length)
  }
  length.to_int()
}

///|
/// Let a loop repeat independently of bar lines.
pub fn StepLayout::StepLayout(
  loop_length~ : Int32,
  step_rate~ : StepRate,
) -> StepLayout raise StepLayoutError {
  { loop_length: checked_length(loop_length.to_int64()), step_rate, }
}

///|
/// Repeat a fixed subdivision for a whole number of clock cycles.
pub fn StepLayout::per_cycle(
  steps_per_cycle~ : Int32,
  cycles~ : Int32 = 1,
) -> StepLayout raise StepLayoutError {
  let step_rate = StepRate(steps=steps_per_cycle)
  let loop_length = checked_length(
    steps_per_cycle.to_int64() * cycles.to_int64(),
  )
  { loop_length, step_rate, }
}
