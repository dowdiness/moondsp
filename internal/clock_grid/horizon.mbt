///|
pub const MAX_HZ : Int64 = 384000L

///|
pub const TICKS_PER_HZ : Int64 = 240000L

///|
/// The last whole tick inside the same musical horizon at every rate.
pub fn last_tick(grid : Int64) -> Int64 {
  let hz = grid / TICKS_PER_HZ
  let max = 9223372036854775807L
  max / MAX_HZ * hz + max % MAX_HZ * hz / MAX_HZ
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
