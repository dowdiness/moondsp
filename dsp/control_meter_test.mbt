// #395. Mono power and difference power from #670, sampled by an integer
// 1 kHz clock. A tap index counts control ticks, never audio frames.

///|
priv struct ControlMeter {
  rate : Int32
  averaging : Double
  lag : Int32
  history : FixedArray[Float]
  mut previous : Double
  mut power : Double
  mut difference : Double
  mut remainder : Int32
  mut write : Int32
  mut held : Float
}

///|
fn ControlMeter::ControlMeter(rate : Int32, lag : Int32) -> ControlMeter {
  guard (rate == 44100 || rate == 48000) && lag >= 0 && lag < 4 else {
    abort("invalid control fixture")
  }
  {
    rate,
    averaging: 0.008 * rate.to_double(),
    lag,
    history: FixedArray::make(4, 0.0F),
    previous: 0.0,
    power: 0.0,
    difference: 0.0,
    remainder: 0,
    write: 0,
    held: 0.0,
  }
}

///|
impl TrialStage for ControlMeter with fn reset(self) {
  self.history.fill(0.0)
  self.previous = 0.0
  self.power = 0.0
  self.difference = 0.0
  self.remainder = 0
  self.write = 0
  self.held = 0.0
}

///|
/// Ingest one dry sample. Both readouts belong to this same completed tick.
fn ControlMeter::observe(self : ControlMeter, x : Float) -> Bool {
  let y = x.to_double()
  let delta = y - self.previous
  self.previous = y
  self.power += (y * y - self.power) / self.averaging
  self.difference += (delta * delta - self.difference) / self.averaging
  self.remainder += 1000
  guard self.remainder >= self.rate else { return false }
  self.remainder -= self.rate
  true
}

///|
fn ControlMeter::rms(self : ControlMeter) -> Double {
  self.power.sqrt()
}

///|
fn ControlMeter::brightness_hz(self : ControlMeter) -> Double {
  energy_brightness(self.rate, self.power, self.difference)
}

///|
/// Apply the same silence floor after either mono or stereo energy integration.
fn energy_brightness(
  rate : Int32,
  power : Double,
  difference : Double,
) -> Double {
  guard power > 1.0e-12 else { return 0.0 }
  let ratio = difference / (4.0 * power + 1.0e-18)
  rate.to_double() / @math.PI * @math.asin(ratio.clamp(min=0.0, max=1.0).sqrt())
}

///|
impl TrialStage for ControlMeter with fn tick(self, x) {
  let active = self.held
  if self.observe(x) {
    let target = self.rms() *
      (1.0 + self.brightness_hz() / self.rate.to_double())
    self.history[self.write] = Float::from_double(target)
    let tap = (self.write + self.history.length() - self.lag) %
      self.history.length()
    self.held = self.history[tap]
    self.write = (self.write + 1) % self.history.length()
  }
  active
}

///|
extend ControlMeter with TrialStage::{tick, reset}

///|
fn meter_smoother(rate : Int32) -> Pole {
  let retain = Float::from_double(@math.exp(-1.0 / (0.004 * rate.to_double())))
  { retain, feed: 1.0F - retain, y: 0.0F, }
}

///|
priv struct DirectMeter {
  detector : ControlMeter
  smoother : Pole
}

///|
impl TrialStage for DirectMeter with fn tick(self, x) {
  let target = self.detector.tick(x)
  self.smoother.tick(target)
}

///|
impl TrialStage for DirectMeter with fn reset(self) {
  self.detector.reset()
  self.smoother.reset()
}
