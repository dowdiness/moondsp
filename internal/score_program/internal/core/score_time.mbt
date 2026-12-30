///|
pub const DEPTH_LIMIT : Int32 = 64

///|
pub const FINEST_GRID : Int64 = 10000000L

///|
pub using @clock_grid {type Position}

///|
using @clock_grid {
  gcd,
  compare_slot,
  rotation,
  loop_offset,
  scramble_offset,
  uniform_slot_index,
}

///|
pub const BUS_MAX : Int64 = 9223372036854775807L

///|
/// Admission proves that every intermediate grid and cycle fits.
fn change_rate(
  position : Position,
  rate_num~ : Int64,
  rate_den~ : Int64,
  offset~ : Int64 = 0L,
  anchor~ : Int64 = 0L,
) -> Unit {
  guard position.try_change_rate(rate_num~, rate_den~, offset~, anchor~) else {
    abort("score clock proof violated")
  }
}

///|
fn mirror(position : Position, anchor~ : Int64) -> Unit {
  guard position.try_mirror(anchor~) else {
    abort("score reflection proof violated")
  }
}

///|
/// A slow operation uses the reciprocal of its written rate. The event
/// query, periodic signals and one-shot signals all read this same ratio.
fn rate_numerator(image : FixedArray[Int32], node : Int32) -> Int64 {
  score_i64(image, if image[node] == TAG_SLOW { node + 7 } else { node + 5 })
}

///|
fn rate_denominator(image : FixedArray[Int32], node : Int32) -> Int64 {
  score_i64(image, if image[node] == TAG_SLOW { node + 5 } else { node + 7 })
}

///|
/// A mirrored sample belongs to the preceding slot at an exact boundary.
fn slot_index(
  position : Position,
  image : FixedArray[Int32],
  node : Int32,
  before : Bool,
) -> Int32 {
  let weighted = image[node] == TAG_WEIGHTED
  let count = if image[node] == TAG_EUCLID {
    image[node + 2]
  } else {
    image[node + 1]
  }
  let ends = node + 4 + image[node + 1]
  let total = (if weighted { image[ends + count - 1] } else { count }).to_int64()
  let phase = position.phase_at(before)
  let mut lo = 0
  let mut hi = count - 1
  while lo < hi {
    let mid = (lo + hi) / 2
    let end = if weighted { image[ends + mid] } else { mid + 1 }
    let cmp = compare_slot(phase, total, position.den, end.to_int64())
    if cmp < 0 || (before && cmp == 0) {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}

///|
fn enter_slot(
  position : Position,
  image : FixedArray[Int32],
  node : Int32,
  before : Bool,
) -> Int32 {
  let lo = slot_index(position, image, node, before)
  let weighted = image[node] == TAG_WEIGHTED
  let count = if image[node] == TAG_EUCLID {
    image[node + 2]
  } else {
    image[node + 1]
  }
  let ends = node + 4 + image[node + 1]
  let total = (if weighted { image[ends + count - 1] } else { count }).to_int64()
  let start = (if weighted && lo > 0 { image[ends + lo - 1] } else { lo }).to_int64()
  let width = if weighted { image[ends + lo].to_int64() - start } else { 1L }
  let cycle = position.cycle_at(before)
  change_rate(
    position,
    rate_num=total,
    rate_den=width,
    offset=-start,
    anchor=cycle,
  )
  lo
}

///|
fn scramble_slot_offset(
  cycle~ : Int64,
  slot~ : Int64,
  slots~ : Int64,
  threshold~ : UInt64,
  seed~ : Int32,
) -> Int64 {
  let base = slot * 2L
  scramble_offset(
    slot~,
    slots~,
    threshold~,
    jump_draw=@random.draw_pair_u53(seed~, first=cycle, second=base),
    target_draw=@random.draw_pair_u53(seed~, first=cycle, second=base + 1L),
  )
}
