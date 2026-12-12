///|
/// A straight line from `from` to `end` in `ticks` ticks: tick by tick it
/// returns `end − left·step`, `left` counting down from `ticks`. Counting
/// down to the end, rather than adding steps from the start, nothing
/// accumulates: the last tick is `end` exactly, the values move
/// monotonically, and no value passes `end`. Before its first tick it reads
/// `from` exactly; at rest (`left == ticks == 0`) it holds `end`. Ramps and
/// envelope stages are both segments.
struct Segment {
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
/// False, resting at `end`, when that step is not finite: no ticks, or a
/// span beyond binary32 range.
fn Segment::start(
  self : Segment,
  from : Float,
  end : Float,
  ticks : Int32,
) -> Bool {
  let step = (end - from) / Float::from_int(ticks)
  guard step.is_finite() else {
    self.rest(end)
    return false
  }
  self.from = from
  self.end = end
  self.step = step
  self.ticks = ticks
  self.left = ticks
  true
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
/// stages take whole ticks. Checked when it is made, outside the render
/// path, so nothing that takes one checks it again.
#valtype
#derive(Eq, Debug)
pub struct Ticks {
  priv count : Int32
}

///|
/// `⌈seconds · sample_rate⌉` ticks. Aborts unless `seconds` is finite and not
/// negative, `sample_rate` is positive, and the count fits 2³¹ − 1 ticks.
pub fn Ticks::of_seconds(seconds : Double, sample_rate : Double) -> Ticks {
  let count = @math.ceil(seconds * sample_rate)
  guard seconds >= 0.0 && sample_rate > 0.0 && count <= 2147483647.0 else {
    abort("not a duration")
  }
  { count: count.to_int(), }
}

///|
/// `count` ticks; aborts when `count` is negative.
pub fn Ticks::of_count(count : Int32) -> Ticks {
  guard count >= 0 else { abort("not a duration") }
  { count, }
}

///|
pub fn Ticks::count(self : Ticks) -> Int32 {
  self.count
}

///|
/// `dsp`'s `ParamRamp` on a `Float`: each new target is reached in exactly
/// `length` ticks along a straight line from the present value. One division
/// per target; per tick one conversion, one multiply and one subtraction
/// while moving, one comparison at rest. The line stays between its ends
/// while `1/length` exceeds about three binary32 rounding steps, about 2²²
/// ticks. A span beyond binary32 range has no line: the ramp jumps.
pub struct Ramp {
  priv segment : Segment
  priv length : Int32
}

///|
/// A ramp resting at `initial` that takes `length` ticks to each new target.
pub fn Ramp::Ramp(initial : Float, length~ : Ticks) -> Ramp {
  { segment: Segment::resting(initial), length: length.count, }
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
/// Move from the present value to `value` over `length` ticks, unless it is
/// already the target.
pub fn Ramp::set_target(self : Ramp, value : Float) -> Unit {
  guard value != self.segment.end else { return }
  // A zero length gives no finite step: the ramp jumps.
  ignore(self.segment.start(self.segment.value(), value, self.length))
}

///|
pub fn Ramp::tick(self : Ramp) -> Float {
  self.segment.tick()
}
