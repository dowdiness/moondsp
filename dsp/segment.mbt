///|
/// A straight line from `from` to `end` over `ticks` ticks of `step`, counted
/// down (ADR-0044 decision 4). A tick plays `end − left·step` for the ticks
/// still `left` after it: nothing accumulates, the last tick is `end`
/// exactly, and the values are monotone, because a rounded product and a
/// rounded difference are monotone in `left`. The line is not biased toward
/// either end. With three roundings (the span, the quotient and the product),
/// `(ticks − 1)·step` stays within the span while
/// `(ticks − 1)/ticks · (1 + 2⁻²⁴)³ ≤ 1`, up to 5,592,405 ticks, so the values
/// stay between the ends. A longer line takes up to two roundings more (the
/// tick counts above 2²⁴), and its first ticks can pass its start by less
/// than 2⁻²⁰ of the span: five roundings reach 5·2⁻²⁴ past it, and rounding
/// the value at most doubles that, since the start is a binary32 value it
/// could round to. The bounds take a normal step, and a span below 2¹²⁷: a
/// span within a few roundings of binary32's largest value can overflow
/// `(ticks − 1)·step`. A step below 2⁻¹²⁶ rounds by up to 2⁻¹⁵⁰ a tick
/// instead. An envelope's spans are levels in [0, 1]. A segment at rest
/// holds its value with no tick left.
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
/// From `from`, arrive at `end` in `ticks` ticks. `ticks` is at least 1 and
/// `end − from` is finite.
fn Segment::start(
  self : Segment,
  from : Float,
  end : Float,
  ticks : Int32,
) -> Unit {
  self.from = from
  self.end = end
  self.step = (end - from) / Float::from_int(ticks)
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
