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
  step_over(
    position.phase_at(side),
    position.den,
    image,
    ends,
    count,
    total,
    side,
  )
}

///|
/// The one of `count` steps that `num / den` of `total` is in.
fn step_over(
  num : Int64,
  den : Int64,
  image : ScoreImage,
  ends : StepEnds,
  count : Int32,
  total : Int64,
  side : BoundarySide,
) -> Int32 {
  let mut lo = 0
  let mut hi = count - 1
  while lo < hi {
    let mid = (lo + hi) / 2
    let end = ends.end(image, mid).to_int64()
    let order = compare_slot(num, total, den, end)
    if order < 0 || (side is Before && order == 0) {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}

///|
/// The child of a `Turns` that plays in `cycle`.
fn @layout.Node::turn_in_cycle(
  self : @layout.Node,
  image : ScoreImage,
  cycle : Int64,
) -> Int32 {
  let ends = self.step_ends(image)
  let count = self.step_count(image)
  let lap = ends.end(image, count - 1).to_int64()
  step_over(rotation(cycle, lap), lap, image, ends, count, lap, After)
}

///|
/// The step that plays at `time`.
fn @layout.Node::step_playing(
  self : @layout.Node,
  image : ScoreImage,
  time : Position,
  side : BoundarySide,
) -> Int32 {
  if self.operation(image) is Turns {
    self.turn_in_cycle(image, time.cycle_at(side))
  } else {
    step_at(time, image, self.step_ends(image), self.step_count(image), side)
  }
}

///|
/// How often all the steps have played before `cycle`. Only those of a `Turns` need more
/// than one cycle for it.
fn @layout.Node::lap_of(
  self : @layout.Node,
  image : ScoreImage,
  cycle : Int64,
) -> Int64 {
  if self.operation(image) is Turns {
    let ends = self.step_ends(image)
    let total = ends.end(image, self.step_count(image) - 1).to_int64()
    (cycle - rotation(cycle, total)) / total
  } else {
    cycle
  }
}

///|
/// How many cycles of its own the child in `step` plays in each lap.
fn @layout.Node::cycles_in_step(
  self : @layout.Node,
  image : ScoreImage,
  step : Int32,
) -> Int64 {
  if self.operation(image) is Turns {
    let ends = self.step_ends(image)
    (ends.end(image, step) - ends.start(image, step)).to_int64()
  } else {
    1L
  }
}

///|
/// How much further than the clock of a `Turns` that of its child in `step` is in `lap`.
fn @layout.Node::turn_offset(
  self : @layout.Node,
  image : ScoreImage,
  step : Int32,
  lap : Int64,
) -> Int64 {
  let ends = self.step_ends(image)
  @clock_grid.turn_offset(
    lap,
    start=ends.start(image, step).to_int64(),
    end=ends.end(image, step).to_int64(),
    total=ends.end(image, self.step_count(image) - 1).to_int64(),
  )
}
