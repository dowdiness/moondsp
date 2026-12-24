///|
/// Slot offset `target - slot` for `.scramble(slots, p, seed)` at `(cycle, slot)`.
///
/// Uses two deterministic draws from `@random.draw_pair_u53`:
/// - `2 * slot`: jump gate against `threshold` (`@random.u53_threshold(p)`).
/// - `2 * slot + 1`: target slot in `0..<slots` via `((draw >> 21) * slots) >> 32`.
///
/// Returns `0L` when the slot does not jump.
pub fn scramble_slot_offset(
  cycle~ : Int64,
  slot~ : Int64,
  slots~ : Int64,
  threshold~ : UInt64,
  seed~ : Int32,
) -> Int64 {
  if threshold == 0UL {
    return 0L
  }
  let base = slot * 2L
  if threshold < 1UL << 53 &&
    @random.draw_pair_u53(seed~, first=cycle, second=base) >= threshold {
    return 0L
  }
  let draw = @random.draw_pair_u53(seed~, first=cycle, second=base + 1L)
  let target = (((draw >> 21) * slots.reinterpret_as_uint64()) >> 32).reinterpret_as_int64()
  target - slot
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
