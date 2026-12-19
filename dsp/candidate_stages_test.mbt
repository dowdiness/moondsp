// #395. This file is also compiled verbatim into the isolated host probe.
// All stages are ready at construction. Only the two wiring combinators
// below are generic or higher-order. The baseline spells out each signal path.

///|
priv trait TrialStage {
  fn tick(Self, Float) -> Float
  fn reset(Self) -> Unit
}

///|
priv struct Chain[A, B] {
  first : A
  second : B
}

///|
fn[A, B] Chain::Chain(first : A, second : B) -> Chain[A, B] {
  { first, second, }
}

///|
impl[A : TrialStage, B : TrialStage] TrialStage for Chain[A, B] with fn tick(
  self,
  x,
) {
  self.second.tick(self.first.tick(x))
}

///|
impl[A : TrialStage, B : TrialStage] TrialStage for Chain[A, B] with fn reset(
  self,
) {
  self.first.reset()
  self.second.reset()
}

///|
/// A tick closure on its own cannot reset a captured line.
priv struct Callbacks {
  run : (Float) -> Float
  clear : () -> Unit
}

///|
fn[A : TrialStage] Callbacks::Callbacks(child : A) -> Callbacks {
  { run: x => child.tick(x), clear: () => child.reset(), }
}

///|
fn Callbacks::then(self : Callbacks, next : Callbacks) -> Callbacks {
  {
    run: x => (next.run)((self.run)(x)),
    clear: () => {
      (self.clear)()
      (next.clear)()
    },
  }
}

///|
impl TrialStage for Callbacks with fn tick(self, x) {
  (self.run)(x)
}

///|
impl TrialStage for Callbacks with fn reset(self) {
  (self.clear)()
}

///|
#valtype
priv struct Level {
  gain : Float
}

///|
fn Level::Level(gain : Float) -> Level {
  guard gain.is_finite() else { abort("nonfinite level") }
  { gain, }
}

///|
impl TrialStage for Level with fn tick(self, x) {
  self.gain * x
}

///|
impl TrialStage for Level with fn reset(_self) {
  ()
}

///|
priv struct Tap {
  line : @dsp.DelayLine
}

///|
fn Tap::Tap() -> Tap {
  let delay = @dsp.DelaySamples::assume_valid(samples=1, capacity=1)
  {
    line: @dsp.DelayLine(delay, feedback=@dsp.FeedbackAmount::assume_valid(0.5)),
  }
}

///|
impl TrialStage for Tap with fn tick(self, x) {
  self.line.tick(x)
}

///|
impl TrialStage for Tap with fn reset(self) {
  self.line.reset()
}

///|
priv struct Pole {
  retain : Float
  feed : Float
  mut y : Float
}

///|
fn Pole::Pole(seconds : Double) -> Pole {
  guard seconds.is_finite() && seconds > 0.0 else {
    abort("invalid time constant")
  }
  let retain = Float::from_double(@math.exp(-1.0 / (48000.0 * seconds)))
  { retain, feed: 1.0F - retain, y: 0.0F, }
}

///|
impl TrialStage for Pole with fn tick(self, x) {
  self.y = self.retain * self.y + self.feed * x
  self.y
}

///|
impl TrialStage for Pole with fn reset(self) {
  self.y = 0.0F
}

///|
priv struct DirectEcho {
  tap : Tap
  level : Level
}

///|
impl TrialStage for DirectEcho with fn tick(self, x) {
  self.level.tick(self.tap.tick(x))
}

///|
impl TrialStage for DirectEcho with fn reset(self) {
  self.tap.reset()
}

///|
priv struct DirectFilter {
  level : Level
  pole : Pole
}

///|
impl TrialStage for DirectFilter with fn tick(self, x) {
  self.pole.tick(self.level.tick(x))
}

///|
impl TrialStage for DirectFilter with fn reset(self) {
  self.pole.reset()
}

///|
/// The outer driver is shared by tests and the measurement harness. Every
/// call is specialized for a complete stage, with no tag in the sample loop.
fn[T : TrialStage] trial_block(
  stage : T,
  input : FixedArray[Float],
  output : FixedArray[Float],
  start : Int32,
  end : Int32,
) -> Unit {
  for n in start..<end {
    output[n] = stage.tick(input[n])
  }
}

///|
extend Level with TrialStage::{tick}

///|
extend Tap with TrialStage::{tick, reset}

///|
extend Pole with TrialStage::{tick, reset}

///|
/// Exact binary fractions spanning [-1/4, 1/4], period 257.
fn trial_input(frames : Int32) -> FixedArray[Float] {
  FixedArray::makei(frames, n => Float::from_int(n * 73 % 257 - 128) / 512.0F)
}

///|
priv struct PhaseRead {
  osc : @dsp.Oscillator
  step : @dsp.PhaseStep
  waveform : @dsp.Waveform
}

///|
fn PhaseRead::PhaseRead(waveform : @dsp.Waveform, hz : Double) -> PhaseRead {
  let step = try! @dsp.PhaseStep::from_hz(hz, @dsp.SampleRate(48000.0))
  { osc: @dsp.Oscillator(), step, waveform, }
}

///|
impl TrialStage for PhaseRead with fn tick(self, offset) {
  self.osc.tick_waveform_offset(
    waveform=self.waveform,
    step=self.step,
    phase_offset_turns=offset,
  )
}

///|
impl TrialStage for PhaseRead with fn reset(self) {
  self.osc.reset()
}

///|
extend PhaseRead with TrialStage::{tick, reset}

///|
priv struct DirectPhasor {
  depth : Level
  ramp : PhaseRead
}

///|
impl TrialStage for DirectPhasor with fn tick(self, x) {
  self.ramp.tick(self.depth.tick(x))
}

///|
impl TrialStage for DirectPhasor with fn reset(self) {
  self.ramp.reset()
}

///|
priv struct DirectPM {
  modulator : PhaseRead
  index : Level
  carrier : PhaseRead
}

///|
impl TrialStage for DirectPM with fn tick(self, x) {
  let m = self.modulator.tick(x)
  self.carrier.tick(self.index.tick(m))
}

///|
impl TrialStage for DirectPM with fn reset(self) {
  self.modulator.reset()
  self.carrier.reset()
}
