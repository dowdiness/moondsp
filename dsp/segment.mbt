///|
/// A straight line from `from` to `end` over `ticks` ticks of `step`, counted
/// down (ADR-0044 decision 4). A tick plays `end − left·step` for the ticks
/// still `left` after it: nothing accumulates, the last tick is `end`
/// exactly, and the values are monotone, because a rounded product and a
/// rounded difference are monotone in `left`. They also stay between the
/// ends, because `start` makes `(ticks − 1)·step` round to no more than the
/// span (see `start`). A segment at rest holds its value with no tick left.
priv struct Segment {
  mut from : Float
  mut end : Float
  mut step : Float
  mut ticks : Int32
  mut left : Int32
}

///|
fn Segment::resting(value : Float) -> Segment {
  { from: value, end: value, step: 0.0, ticks: 0, left: 0, }
}

///|
/// Hold `value` until the next start.
fn Segment::rest(self : Segment, value : Float) -> Unit {
  self.from = value
  self.end = value
  self.step = 0.0
  self.ticks = 0
  self.left = 0
}

///|
/// Longest segment whose step needs no shrinking: three roundings (the span,
/// the quotient and the product) cannot carry `(ticks − 1)·step` past the
/// span while `(ticks − 1)/ticks · (1 + 2⁻²⁴)³ ≤ 1`, that is up to about
/// 5,592,405 ticks.
const UNSHRUNK_TICKS : Int32 = 4194304

///|
/// 1 − 2⁻²¹, exact in binary32. Longer segments take up to three roundings
/// more (`ticks` and `ticks − 1` above 2²⁴, and this product): six in all,
/// which `(1 + 2⁻²⁴)⁶ · (1 − 2⁻²¹) < 1` absorbs.
const SHRINK : Float = 0.999999523162841796875

///|
/// From `from`, arrive at `end` in `ticks` ticks. `ticks` is at least 1 and
/// `end − from` is finite. A segment longer than `UNSHRUNK_TICKS` takes a
/// step shorter by `SHRINK`, so its first tick stays between its ends at
/// any length; its line then sits at most 8 binary32 steps of the span from
/// the exact one, toward its end. The bounds take a normal step: one below
/// 2⁻¹²⁶ (a span under about 2⁻⁹⁵ over a long segment) rounds by up to
/// 2⁻¹⁵⁰ a tick instead, and its first tick can pass its start by that.
fn Segment::start(
  self : Segment,
  from : Float,
  end : Float,
  ticks : Int32,
) -> Unit {
  let step = (end - from) / Float::from_int(ticks)
  self.from = from
  self.end = end
  self.step = if ticks > UNSHRUNK_TICKS { step * SHRINK } else { step }
  self.ticks = ticks
  self.left = ticks
}

///|
/// The value the segment is at: its start before its first tick, then the
/// value of its last tick.
fn Segment::value(self : Segment) -> Float {
  if self.left == self.ticks {
    self.from
  } else {
    self.end - Float::from_int(self.left) * self.step
  }
}

///|
fn Segment::tick(self : Segment) -> Float {
  let left = self.left
  guard left > 0 else { return self.end }
  self.left = left - 1
  self.end - Float::from_int(left - 1) * self.step
}
