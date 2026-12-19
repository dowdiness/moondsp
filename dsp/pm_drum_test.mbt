// #396. A small mono instrument, with no patch or player dependencies.
// Each strike starts both read phases at zero. A zero-length decay is idle.
// The old value is audible for exactly 'length' ticks, then exactly zero.

///|
priv struct Burst {
  retain : Float
  length : Int32
  mut level : Float
  mut left : Int32
}

///|
fn Burst::Burst(tau_samples : Int32, length : Int32) -> Burst {
  guard tau_samples > 0 && length >= 0 else { abort("invalid decay") }
  let retain = Float::from_double(@math.exp(-1.0 / tau_samples.to_double()))
  { retain, length, level: 0.0, left: 0, }
}

///|
fn Burst::start(self : Burst, peak : Float) -> Unit {
  self.left = if peak == 0.0F { 0 } else { self.length }
  self.level = if self.left == 0 { 0.0F } else { peak }
}

///|
fn Burst::tick(self : Burst) -> Float {
  let y = self.level
  if self.left > 0 {
    self.left -= 1
    self.level = if self.left == 0 { 0.0F } else { y * self.retain }
  }
  y
}

///|
priv trait DrumTone {
  fn sample(Self, Float, Float, Float) -> Float
  fn rewind(Self) -> Unit
}

///|
priv struct StraightPM {
  modulator : @dsp.Oscillator
  carrier : @dsp.Oscillator
}

///|
fn StraightPM::StraightPM() -> StraightPM {
  { modulator: @dsp.Oscillator(), carrier: @dsp.Oscillator(), }
}

///|
impl DrumTone for StraightPM with fn sample(self, turns, depth, level) {
  let m = self.modulator.tick_sine(
    step=@dsp.PhaseStep::from_float_turns(3.125F * turns),
  )
  level *
  self.carrier.tick_sine_offset(
    step=@dsp.PhaseStep::from_float_turns(turns),
    phase_offset_turns=depth * m,
  )
}

///|
impl DrumTone for StraightPM with fn rewind(self) {
  self.modulator.reset()
  self.carrier.reset()
}

///|
/// Live step and scale are written before the pair consumes this sample.
/// No fresh callback or chain is needed when the pitch changes.
priv struct DrumOp {
  osc : @dsp.Oscillator
  mut step : @dsp.PhaseStep
  mut scale : Float
}

///|
fn DrumOp::DrumOp() -> DrumOp {
  {
    osc: @dsp.Oscillator(),
    step: @dsp.PhaseStep::from_float_turns(0.0),
    scale: 0.0,
  }
}

///|
impl TrialStage for DrumOp with fn tick(self, offset) {
  self.scale *
  self.osc.tick_sine_offset(step=self.step, phase_offset_turns=offset)
}

///|
impl TrialStage for DrumOp with fn reset(self) {
  self.osc.reset()
}

///|
priv struct SerialPM {
  pair : Chain[DrumOp, DrumOp]
}

///|
fn SerialPM::SerialPM() -> SerialPM {
  { pair: Chain(DrumOp(), DrumOp()), }
}

///|
impl DrumTone for SerialPM with fn sample(self, turns, depth, level) {
  let chain = self.pair
  chain.first.step = @dsp.PhaseStep::from_float_turns(3.125F * turns)
  chain.first.scale = depth
  chain.second.step = @dsp.PhaseStep::from_float_turns(turns)
  chain.second.scale = level
  TrialStage::tick(chain, 0.0F)
}

///|
impl DrumTone for SerialPM with fn rewind(self) {
  TrialStage::reset(self.pair)
}

///|
priv struct PmDrum[T] {
  tone : T
  volume : Burst
  index : Burst
  drop : Burst
}

///|
fn[T] PmDrum::PmDrum(tone : T) -> PmDrum[T] {
  {
    tone,
    volume: Burst(960, 7680),
    index: Burst(384, 3072),
    drop: Burst(576, 4608),
  }
}

///|
/// A zero strike is the reset. Each nonzero strike replaces the entire tail.
fn[T : DrumTone] PmDrum::strike(self : PmDrum[T], velocity : Float) -> Unit {
  self.tone.rewind()
  self.volume.start(0.75F * velocity)
  self.index.start(0.44F * velocity)
  self.drop.start(192.0F / 48000.0F * velocity)
}

///|
fn[T : DrumTone] PmDrum::tick(self : PmDrum[T]) -> Float {
  if self.volume.left == 0 {
    return 0.0F
  }
  let turns = 144.0F / 48000.0F + self.drop.tick()
  self.tone.sample(turns, self.index.tick(), self.volume.tick())
}

///|
const DRUM_FRAMES : Int32 = 576000

///|
fn drum_score() -> FixedArray[Float] {
  [1, 0, 0.45, 0, 0.75, 0.40, 0, 0.55, 1, 0, 0, 0.32, 0.72, 0, 0.50, 0.38]
}

///|
/// One repeating score. Keep the clock in units of 1/48000 cell so the
/// fixed run's eighth notes land exactly every 6000 frames.
priv struct DrumTake {
  pattern : FixedArray[Float]
  audio : FixedArray[Float]
  cells : FixedArray[Int32]
  rates : FixedArray[Double]
  base : Double
  gain : Double
  mut frame : Int32
  mut steps : Int32
  mut phase : Double
  mut window : Double
  mut speed : Double
}

///|
fn DrumTake::DrumTake(base : Double, gain : Double) -> DrumTake {
  // The three scores stay below 32 cells/s. Even at 32 there are at
  // least 1500 frames between crossings.
  guard base > 0.0 && base <= 10.0 && gain >= 0.0 && gain <= 20.0 else {
    abort("rate outside drum fixture")
  }
  {
    pattern: drum_score(),
    audio: FixedArray::make(DRUM_FRAMES, @float.not_a_number),
    cells: FixedArray::make(DRUM_FRAMES / 1500 + 1, -1),
    rates: FixedArray::make(DRUM_FRAMES / 48, 0.0),
    base,
    gain,
    frame: 0,
    steps: 0,
    phase: 48000.0,
    window: 0.0,
    speed: base,
  }
}

///|
fn[T : DrumTone] DrumTake::block(
  self : DrumTake,
  drum : PmDrum[T],
  end : Int32,
) -> Unit {
  for n in self.frame..<end {
    if self.phase >= 48000.0 {
      self.phase -= 48000.0
      let velocity = self.pattern[self.steps % self.pattern.length()]
      self.cells[self.steps] = n
      self.steps += 1
      if velocity > 0.0F {
        drum.strike(velocity)
      }
    }
    let y = drum.tick()
    self.audio[n] = y
    self.phase += self.speed
    self.window += y.to_double().abs()
    if n % 48 == 47 {
      self.rates[n / 48] = self.speed
      self.speed = self.base + self.gain * (self.window / 48.0)
      self.window = 0.0
    }
  }
  self.frame = end
}

///|
fn DrumTake::mean_rate(self : DrumTake) -> Double {
  let mut total = 0.0
  for value in self.rates {
    total += value
  }
  total / self.rates.length().to_double()
}
