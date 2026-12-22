// #395. Compare holding the 1 kHz control target with a causal linear ramp
// over the following mixed-rate tick interval. The meter and clock stay local.

///|
priv struct RampMeter {
  meter : ControlMeter
  mut current : Float
  mut from : Float
  mut to : Float
  mut step : Int32
  mut length : Int32
}

///|
fn RampMeter::RampMeter(rate : Int32, lag : Int32) -> RampMeter {
  {
    meter: ControlMeter(rate, lag),
    current: 0,
    from: 0,
    to: 0,
    step: 0,
    length: 0,
  }
}

///|
impl TrialStage for RampMeter with fn reset(self) {
  self.meter.reset()
  self.current = 0
  self.from = 0
  self.to = 0
  self.step = 0
  self.length = 0
}

///|
/// Emit the value for this sample, then let the meter observe it and
/// schedule a new ramp for the following interval. The tick frame itself
/// still returns the old target, matching ControlMeter.
impl TrialStage for RampMeter with fn tick(self, x) {
  let out = self.current
  let before = self.meter.write
  ignore(self.meter.tick(x))
  if self.meter.write != before {
    self.from = out
    self.to = self.meter.held
    self.length = (self.meter.rate - self.meter.remainder + 999) / 1000
    self.step = 0
  }
  if self.length > 0 && self.step < self.length {
    self.step += 1
    self.current = if self.step == self.length {
      self.to
    } else {
      self.from +
      (self.to - self.from) *
      Float::from_double(self.step.to_double() / self.length.to_double())
    }
  } else if self.length == 0 {
    self.current = out
  }
  out
}

///|
extend RampMeter with TrialStage::{tick, reset}

///|
priv struct DirectRampMeter {
  detector : RampMeter
  smoother : Pole
}

///|
impl TrialStage for DirectRampMeter with fn tick(self, x) {
  let target = self.detector.tick(x)
  self.smoother.tick(target)
}

///|
impl TrialStage for DirectRampMeter with fn reset(self) {
  self.detector.reset()
  self.smoother.reset()
}
