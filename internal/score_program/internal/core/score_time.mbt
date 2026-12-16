///|
pub const DEPTH_LIMIT : Int32 = 64

///|
pub const SCORE_GROWTH : Int64 = 10000000L

///|
pub using @clock_grid {type Position}

///|
using @clock_grid {gcd, compare_slot, rotation}

///|
pub const BUS_MAX : Int64 = 9223372036854775807L

///|
/// Admission proves that every intermediate grid and cycle fits.
fn retime(
  t : Position,
  rate_num~ : Int64,
  rate_den~ : Int64,
  offset~ : Int64 = 0L,
  anchor~ : Int64 = 0L,
) -> Unit {
  guard t.try_retime(rate_num~, rate_den~, offset~, anchor~) else {
    abort("score clock proof violated")
  }
}

///|
fn reflect_time(t : Position, anchor~ : Int64) -> Unit {
  guard t.try_reflect(anchor~) else { abort("score reflection proof violated") }
}

///|
/// A slow operation uses the reciprocal of its written rate. The event
/// query, periodic signals and one-shot signals all read this same ratio.
fn rate_numerator(w : Image, op : Int32) -> Int64 {
  image_score_i64(w, if w[op] == 16 { op + 7 } else { op + 5 })
}

///|
fn rate_denominator(w : Image, op : Int32) -> Int64 {
  image_score_i64(w, if w[op] == 16 { op + 5 } else { op + 7 })
}

///|
/// A mirrored sample belongs to the preceding slot at an exact boundary.
fn slot_index(
  position : Position,
  words : Image,
  op : Int32,
  before : Bool,
) -> Int32 {
  let weighted = words[op] == 14
  let count = if words[op] == 18 { words[op + 2] } else { words[op + 1] }
  let ends = op + 4 + words[op + 1]
  let total = (if weighted { words[ends + count - 1] } else { count }).to_int64()
  let phase = position.phase(before)
  let mut lo = 0
  let mut hi = count - 1
  while lo < hi {
    let mid = (lo + hi) / 2
    let end = if weighted { words[ends + mid] } else { mid + 1 }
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
  words : Image,
  op : Int32,
  before : Bool,
) -> Int32 {
  let lo = slot_index(position, words, op, before)
  let weighted = words[op] == 14
  let count = if words[op] == 18 { words[op + 2] } else { words[op + 1] }
  let ends = op + 4 + words[op + 1]
  let total = (if weighted { words[ends + count - 1] } else { count }).to_int64()
  let start = (if weighted && lo > 0 { words[ends + lo - 1] } else { lo }).to_int64()
  let width = if weighted { words[ends + lo].to_int64() - start } else { 1L }
  let cycle = position.cycle(before)
  retime(position, rate_num=total, rate_den=width, offset=-start, anchor=cycle)
  lo
}
