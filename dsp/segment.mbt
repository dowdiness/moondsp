///|
/// A straight line from a start to `target` over a whole number of ticks,
/// counted down (ADR-0044 decision 4), played in pieces of at most `PIECE`
/// ticks. A piece runs from its `from` to its `end` and a tick plays
/// `end − left·step` for the ticks still `left` after it: nothing
/// accumulates, a piece's last tick is its `end` exactly, and its values are
/// monotone, because a rounded product and a rounded difference are monotone
/// in `left`. A piece's values also stay between its ends: with three
/// roundings (the span, the quotient and the product), `(ticks − 1)·step`
/// stays within the span while `(ticks − 1)/ticks · (1 + 2⁻²⁴)³ ≤ 1`, up to
/// about 5,592,405 ticks. A longer line ends its pieces on breakpoints on the
/// line, in order and between its ends, so the whole line is monotone, stays
/// between its ends and ends on `target`. The bounds take a normal step: one
/// below 2⁻¹²⁶ rounds by up to 2⁻¹⁵⁰ a tick, and its first tick can pass its
/// start by up to `(ticks − 1)·2⁻¹⁵⁰`. A segment at rest holds its value with
/// no tick left.
priv struct Segment {
  mut from : Float
  mut end : Float
  mut step : Float
  mut ticks : Int32
  mut left : Int32
  /// The line's end, which its last piece ends on.
  mut target : Float
  /// The line's step, for its breakpoints; 0 for a line of one piece.
  mut line : Float
  /// The line's ticks after this piece.
  mut beyond : Int32
}

///|
/// The longest piece: comfortably within the three-rounding bound.
const PIECE : Int32 = 4194304

///|
fn Segment::resting(value : Float) -> Segment {
  {
    from: value,
    end: value,
    step: 0.0,
    ticks: 0,
    left: 0,
    target: value,
    line: 0.0,
    beyond: 0,
  }
}

///|
/// Hold `value` until the next start.
fn Segment::rest(self : Segment, value : Float) -> Unit {
  self.from = value
  self.end = value
  self.step = 0.0
  self.ticks = 0
  self.left = 0
  self.target = value
  self.line = 0.0
  self.beyond = 0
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
  self.target = end
  self.beyond = ticks
  self.line = if ticks > PIECE {
    (end - from) / Float::from_int(ticks)
  } else {
    0.0
  }
  self.piece(from)
}

///|
/// Start the line's next piece from `from`: the rest of the line, or
/// `PIECE` ticks to the breakpoint `beyond` ticks before its end. That
/// breakpoint is `target − beyond·line`: in five roundings at most
/// `beyond/ticks · (1 + 2⁻²⁴)⁵` of the span from the end, where `beyond/ticks`
/// is at most 1 − 2⁻⁹, so it lies between the line's ends, and breakpoints
/// with fewer ticks beyond come closer to the end.
fn Segment::piece(self : Segment, from : Float) -> Unit {
  let ticks = self.beyond.min(PIECE)
  self.beyond = self.beyond - ticks
  let end = if self.beyond == 0 {
    self.target
  } else {
    self.target - Float::from_int(self.beyond) * self.line
  }
  self.from = from
  self.end = end
  self.step = (end - from) / Float::from_int(ticks)
  self.ticks = ticks
  self.left = ticks
}

///|
/// After a piece's last tick, start the next one; false when the line has
/// ended.
fn Segment::next_piece(self : Segment) -> Bool {
  guard self.beyond > 0 else { return false }
  self.piece(self.end)
  true
}

///|
/// The value the segment is at: its piece's start before the piece's first
/// tick, then the value of its last tick.
fn Segment::value(self : Segment) -> Float {
  if self.left == self.ticks {
    self.from
  } else {
    self.end - Float::from_int(self.left) * self.step
  }
}

///|
/// One tick of the present piece. After the piece's last tick the caller
/// goes on with `next_piece`.
fn Segment::tick(self : Segment) -> Float {
  let left = self.left
  guard left > 0 else { return self.end }
  self.left = left - 1
  self.end - Float::from_int(left - 1) * self.step
}
