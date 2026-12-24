///|
/// Map a 53-bit uniform draw in `[0, 2^53)` to a target slot in `0..<slots`
/// using `((draw >> 21) * slots) >> 32`.
pub fn scramble_target(draw : UInt64, slots : Int64) -> Int64 {
  (((draw >> 21) * slots.reinterpret_as_uint64()) >> 32).reinterpret_as_int64()
}

///|
/// Slot index in `0..<slots` for a uniform `slots`-way split of the cycle.
/// Boundaries are right-inclusive only for a limit from below (`before = true`).
pub fn uniform_slot_index(
  position : Position,
  slots : Int32,
  before : Bool,
) -> Int32 {
  let total = slots.to_int64()
  let phase = position.phase(before)
  let mut lo = 0
  let mut hi = slots - 1
  while lo < hi {
    let mid = (lo + hi) / 2
    let cmp = compare_slot(phase, total, position.den, (mid + 1).to_int64())
    if cmp < 0 || (before && cmp == 0) {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}
