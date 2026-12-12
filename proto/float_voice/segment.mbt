///|
/// A straight line from `from` to `end` in `ticks` ticks: tick by tick it
/// returns `end − left·step`, `left` counting down from `ticks`. Counting
/// down to the end, rather than adding steps from the start, nothing
/// accumulates: the last tick is `end` exactly, the values move
/// monotonically, and no value passes `end`. Before its first tick it reads
/// `from` exactly; at rest (`left == ticks == 0`) it holds `end`. Ramps and
/// envelope stages are both segments.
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
/// From `from`, arrive at `end` in `ticks` ticks of `(end − from) / ticks`.
/// `ticks` is at least 1 and `end − from` is finite: every caller has one
/// `Over(ticks)` and a span its own values keep finite.
fn Segment::start(
  self : Segment,
  from : Float,
  end : Float,
  ticks : Int32,
) -> Unit {
  let step = (end - from) / Float::from_int(ticks)
  self.from = from
  self.end = end
  self.step = step
  self.ticks = ticks
  self.left = ticks
}

///|
/// The present value: `from` before the first tick, then the last value
/// played.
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

///|
/// A duration in whole ticks, as `RampTime` holds one: ramps and envelope
/// stages take whole ticks. `Instant` takes none; `Over(n)` takes `n ≥ 1`.
/// Made only by `of_seconds` and `of_count`, outside the render path, so
/// nothing that takes one checks it again; read it by matching.
#valtype
#derive(Eq, Debug)
pub enum Ticks {
  Instant
  Over(Int32)
}

///|
/// `⌈seconds · sample_rate⌉` ticks, refused unless `seconds` is finite and
/// not negative and the count fits 2³¹ − 1 ticks.
pub fn Ticks::of_seconds(
  seconds : Double,
  sample_rate : SampleRate,
) -> Ticks raise InvalidSetting {
  let count = @math.ceil(checked_seconds(seconds) * sample_rate.hz)
  guard count <= 2147483647.0 else { raise TooLong }
  whole_ticks(count.to_int())
}

///|
/// `count` ticks, refused when `count` is negative.
pub fn Ticks::of_count(count : Int32) -> Ticks raise InvalidSetting {
  guard count >= 0 else { raise Negative }
  whole_ticks(count)
}

///|
/// `count`, not negative, as a duration.
fn whole_ticks(count : Int32) -> Ticks {
  if count == 0 {
    Instant
  } else {
    Over(count)
  }
}

///|
/// `dsp`'s `ParamRamp` on a `Float`: each new target is reached in exactly
/// `length` ticks along a straight line from the present value. One division
/// per target; per tick one conversion, one multiply and one subtraction
/// while moving, one comparison at rest. The line stays between its ends
/// while `1/length` exceeds about three binary32 rounding steps, about 2²²
/// ticks; past that, with a span near binary32's limit, a tick can overflow.
/// A span beyond binary32 range has no line: the ramp jumps.
pub struct Ramp {
  priv segment : Segment
  priv length : Ticks
}

///|
/// A ramp resting at `initial` that takes `length` ticks to each new target.
pub fn Ramp::Ramp(initial : Float, length~ : Ticks) -> Ramp {
  { segment: Segment::resting(initial), length, }
}

///|
pub fn Ramp::current(self : Ramp) -> Float {
  self.segment.value()
}

///|
pub fn Ramp::target(self : Ramp) -> Float {
  self.segment.end
}

///|
/// Jump to `value` and rest there.
pub fn Ramp::reset(self : Ramp, value : Float) -> Unit {
  self.segment.rest(value)
}

///|
/// Move from the present value to `value` over `length` ticks; an instant
/// ramp, or a span beyond binary32 range, which has no line, jumps there. A
/// ramp already heading for `value` goes on unchanged rather than starting
/// over: that is a transition of the ramp, not a check of its input.
pub fn Ramp::set_target(self : Ramp, value : Float) -> Unit {
  guard value != self.segment.end else { return }
  let from = self.segment.value()
  match self.length {
    Over(ticks) if (value - from).is_finite() =>
      self.segment.start(from, value, ticks)
    _ => self.segment.rest(value)
  }
}

///|
pub fn Ramp::tick(self : Ramp) -> Float {
  self.segment.tick()
}
