///|
/// The step clock advances `steps` times in `cycles` clock cycles.
/// Both fields are positive and the fraction is in lowest terms.
#valtype
#derive(Eq, Debug)
pub struct StepRate {
  steps : Int32
  cycles : Int32
}

///|
pub extend StepRate with Eq::{not_equal, equal}

///|
pub extend StepRate with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Bound the tick arithmetic independently of the number of stored steps.
/// At 384 kHz one period scaled by the numerator fits in 6.04e15 ticks.
const MAX_RATE_PRODUCT : Int64 = 65536L

///|
/// In 4/4, `StepRate(steps=16)` gives sixteenths and
/// `StepRate(steps=16, cycles=3)` gives dotted eighths.
/// After reduction the product of the fields must be at most 65,536.
pub fn StepRate::StepRate(
  steps~ : Int32,
  cycles~ : Int32 = 1,
) -> StepRate raise StepLayoutError {
  guard steps > 0 && cycles > 0 else { raise InvalidRate(steps, cycles) }
  let divisor = @clock_grid.gcd(steps.to_int64(), cycles.to_int64())
  let step_count = steps.to_int64() / divisor
  let cycle_count = cycles.to_int64() / divisor
  guard step_count * cycle_count <= MAX_RATE_PRODUCT else {
    raise InvalidRate(steps, cycles)
  }
  { steps: step_count.to_int(), cycles: cycle_count.to_int(), }
}

///|
fn StepRate::period_ticks(self : StepRate, clock : Clock) -> Int64 {
  clock.ticks_per_cycle() * self.cycles.to_int64()
}

///|
fn floor_div(numerator : Int64, denominator : Int64) -> Int64 {
  let quotient = numerator / denominator
  if numerator % denominator < 0L {
    quotient - 1L
  } else {
    quotient
  }
}

///|
fn following_step(step : Int32, length : Int32) -> Int32 {
  if step + 1 == length {
    0
  } else {
    step + 1
  }
}
