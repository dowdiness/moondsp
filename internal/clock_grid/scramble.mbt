///|
/// Slot offset `target - slot` for `.scramble(slots, p, seed)`, given the two
/// 53-bit draws `(jump_draw, target_draw)` and threshold in `[0, 2^53]`.
pub fn scramble_offset(
  slot~ : Int64,
  slots~ : Int64,
  threshold~ : UInt64,
  jump_draw~ : UInt64,
  target_draw~ : UInt64,
) -> Int64 {
  if threshold == 0UL || (threshold < 1UL << 53 && jump_draw >= threshold) {
    return 0L
  }
  (((target_draw >> 21) * slots.reinterpret_as_uint64()) >> 32).reinterpret_as_int64() -
  slot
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
  let phase = position.phase_at(before)
  let mut lo = 0
  let mut hi = slots - 1
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    let cmp = compare_slot(phase, total, position.den, (mid + 1).to_int64())
    if cmp < 0 || (before && cmp == 0) {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}
