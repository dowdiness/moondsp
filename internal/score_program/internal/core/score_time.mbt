///|
pub const DEPTH_LIMIT : Int32 = 64

///|
pub const FINEST_GRID : Int64 = 10000000L

///|
pub using @clock_grid {type Position, type BoundarySide}

///|
using @clock_grid {gcd, compare_slot, rotation, loop_offset, uniform_slot_index}

///|
pub using @clock_grid {MAX_TIME}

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
/// Go back to the clock from which `change_rate` came with the same numbers.
fn undo_rate(
  position : Position,
  rate_num~ : Int64,
  rate_den~ : Int64,
  offset~ : Int64,
  anchor~ : Int64,
) -> Unit {
  change_rate(
    position,
    rate_num=rate_den,
    rate_den=rate_num,
    offset=-offset,
    anchor~,
  )
}

///|
fn mirror(position : Position, anchor~ : Int64) -> Unit {
  guard position.try_mirror(anchor~) else {
    abort("score reflection proof violated")
  }
}

///|
/// Subtract phases on their joint grid, never absolute numerators. For the start of a
/// part the compiler includes both the repeat and the part in that grid.
fn subtract(position : Position, n : Int64, d : Int64) -> Unit {
  guard position.try_shift(n, d, subtract=true) else {
    abort("score shift proof violated")
  }
}

///|
fn add(position : Position, n : Int64, d : Int64) -> Unit {
  guard position.try_shift(n, d, subtract=false) else {
    abort("score shift proof violated")
  }
}

///|
fn at_or_after(position : Position, n : Int64, d : Int64) -> Bool {
  if position.cycle != n / d {
    return position.cycle > n / d
  }
  let g = gcd(position.den, d)
  position.num * (d / g) >= n % d * (position.den / g)
}

///|
/// The one of `count` steps that `position` is in, on the side of a boundary that `side`
/// says.
fn step_at(
  position : Position,
  image : ScoreImage,
  ends : StepEnds,
  count : Int32,
  side : BoundarySide,
) -> Int32 {
  let total = ends.end(image, count - 1).to_int64()
  let phase = position.phase_at(side)
  let mut lo = 0
  let mut hi = count - 1
  while lo < hi {
    let mid = (lo + hi) / 2
    let end = ends.end(image, mid).to_int64()
    let order = compare_slot(phase, total, position.den, end)
    if order < 0 || (side is Before && order == 0) {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}
