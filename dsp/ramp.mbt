///|
/// A ramp's length in whole samples, `⌈seconds · sample_rate⌉`, from 0 (a
/// jump) to 2,147,483,647.
#valtype
pub struct RampTime {
  priv samples : Int32
}

///|
pub fn RampTime::seconds(
  seconds : Double,
  sample_rate : SampleRate,
) -> RampTime raise DspValueError {
  guard ramp_time(seconds, sample_rate) is Some(length) else {
    raise InvalidRampTime(seconds)
  }
  length
}

///|
pub fn RampTime::assume_valid_seconds(
  seconds : Double,
  sample_rate : SampleRate,
) -> RampTime {
  guard ramp_time(seconds, sample_rate) is Some(length) else {
    abort("not a ramp time")
  }
  length
}

///|
fn ramp_time(seconds : Double, sample_rate : SampleRate) -> RampTime? {
  guard whole_samples(seconds, sample_rate.hz()) is Some(samples) else {
    return None
  }
  Some({ samples, })
}

///|
/// A control that moves in a straight line to each new target over its
/// length, then rests: one counted segment (ADR-0044 decision 4). A new
/// target starts a line from the present value, with one division; each
/// sample costs one conversion, one multiply and one subtraction while
/// moving and one comparison at rest. The last sample of a line is its
/// target exactly and the values are monotone. Up to 5,592,405 samples
/// (about 116 s at 48 kHz) they stay between the line's ends; a longer line
/// can pass its start by less than 2⁻²⁰ of its span in its first samples.
pub struct Ramp {
  priv segment : Segment
  priv length : Int32
}

///|
/// A ramp resting at `initial` that takes `duration` to each new target.
pub fn Ramp::Ramp(initial : Float, duration~ : RampTime) -> Ramp {
  { segment: Segment::resting(initial), length: duration.samples, }
}

///|
/// The present value: the value of the last sample, or the start of a line
/// not yet ticked.
pub fn Ramp::current(self : Ramp) -> Float {
  self.segment.value()
}

///|
/// The value the ramp moves toward or rests at.
pub fn Ramp::target(self : Ramp) -> Float {
  self.segment.end
}

///|
/// Jump to `value` and rest there.
pub fn Ramp::reset(self : Ramp, value : Float) -> Unit {
  self.segment.rest(value)
}

///|
/// Move from the present value to `value` over the ramp's length. A ramp of
/// length 0, or a span that is not finite, which has no line, jumps there.
/// A ramp already heading for `value` goes on unchanged rather than
/// starting over.
pub fn Ramp::set_target(self : Ramp, value : Float) -> Unit {
  guard value != self.segment.end else { return }
  let from = self.segment.value()
  if self.length > 0 && (value - from).is_finite() {
    self.segment.start(from, value, self.length)
  } else {
    self.segment.rest(value)
  }
}

///|
/// Advance the ramp by one sample and return its value.
pub fn Ramp::tick(self : Ramp) -> Float {
  self.segment.tick()
}
