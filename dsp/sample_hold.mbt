///|
/// Takes a wave so many times a second, and holds each value until the next.
///
/// The moments fall between samples, so a rate need not divide the sample rate: the value is
/// that of the straight line between the two samples around it. A sample in which the value
/// changes has a share of both. So the only new tones are those of the rate itself. What
/// comes out is half a sample late.
struct SampleHold {
  /// Seconds.
  period : Float
  /// The part of the way to the next moment that is over, in Q0.32.
  mut phase : UInt32
  mut last : Float
  mut held : Float
  mut is_new : Bool
}

///|
/// The lowest rate, in hertz. Lower ones count as this. A wave that is over then goes on
/// for 10 seconds at most.
pub const MIN_HOLD_RATE_HZ : Double = 0.1

///|
const MIN_HOLD_RATE_HZ_F : Float = 0.1

///|
pub fn SampleHold::SampleHold(sample_rate : SampleRate) -> SampleHold {
  {
    period: Float::from_double(1.0 / sample_rate.hz),
    phase: 0,
    last: 0.0,
    held: 0.0,
    is_new: true,
  }
}

///|
pub fn SampleHold::reset(self : SampleHold) -> Unit {
  self.phase = 0
  self.last = 0.0
  self.held = 0.0
  self.is_new = true
}

///|
/// One sample. The first is taken at once. The rate, in hertz, can be another one each time.
/// It counts as `MIN_HOLD_RATE_HZ` below that or if it is not a number, and as the sample
/// rate above that. A sample that is not a number counts as 0.
pub fn SampleHold::tick(
  self : SampleHold,
  sample : Float,
  rate~ : Float,
) -> Float {
  let to = shaped_input(sample)
  let from = self.last
  self.last = to
  if self.is_new {
    self.is_new = false
    self.held = to
    return to
  }
  let step = hold_step(rate, self.period)
  self.phase += step
  let before = self.held
  if self.phase >= step {
    return before
  }
  // How much of this sample was left when the moment came.
  let left = Float::from_uint(self.phase) / Float::from_uint(step)
  self.held = to + (from - to) * left
  before + (self.held - before) * left
}

///|
/// How much of the way to the next moment a sample is, in Q0.32.
fn hold_step(rate : Float, period : Float) -> UInt32 {
  // False for what is not a number.
  let rate = if rate > MIN_HOLD_RATE_HZ_F { rate } else { MIN_HOLD_RATE_HZ_F }
  let turns = rate * period
  if turns < 1.0 {
    units_of_turns(turns).unwrap_or(0)
  } else {
    4294967295
  }
}
