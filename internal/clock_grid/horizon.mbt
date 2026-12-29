///|
pub const MAX_HZ : Int64 = 384000L

///|
pub const TICKS_PER_HZ : Int64 = 240000L

///|
pub const MAX_TIME : Int64 = 9223372036854775807L

///|
/// The last whole tick inside the same musical horizon at every rate.
pub fn last_tick(grid : Int64) -> Int64 {
  let hz = grid / TICKS_PER_HZ
  MAX_TIME / MAX_HZ * hz + MAX_TIME % MAX_HZ * hz / MAX_HZ
}

///|
pub fn add_overflows(a : Int64, b : Int64) -> Bool {
  (b > 0L && a > MAX_TIME - b) || (b <= 0L && a < -MAX_TIME - b)
}

///|
pub fn mul_overflows(a : Int64, b : Int64) -> Bool {
  let min = -MAX_TIME - 1L
  if a == min || b == min {
    return true
  }
  let aa = if a < 0L { -a } else { a }
  let bb = if b < 0L { -b } else { b }
  bb != 0L && aa > MAX_TIME / bb
}

///|
pub fn ceil_div(numerator : Int64, denominator : Int64) -> Int64 {
  let quotient = numerator / denominator
  if numerator % denominator > 0L {
    quotient + 1L
  } else {
    quotient
  }
}

///|
pub fn wide_high(a : Int64, b : Int64) -> UInt64 {
  let a = a.reinterpret_as_uint64()
  let b = b.reinterpret_as_uint64()
  let mask = 0xFFFFFFFFUL
  let low = (a & mask) * (b & mask)
  let cross_a = (a >> 32) * (b & mask)
  let cross_b = (a & mask) * (b >> 32)
  let carry = ((low >> 32) + (cross_a & mask) + (cross_b & mask)) >> 32
  (a >> 32) * (b >> 32) + (cross_a >> 32) + (cross_b >> 32) + carry
}
