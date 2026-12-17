///|
/// First table index in this clock cycle. At start, the last played sample
/// is treated as belonging to cycle -1, just before the first loop.
fn cycle_base(cycle : Int64, cycles : Int32, steps_per_cycle : Int32) -> Int32 {
  let cycles = cycles.to_int64()
  let index = cycle % cycles
  (if index < 0L { index + cycles } else { index }).to_int() * steps_per_cycle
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
