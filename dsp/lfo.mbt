///|
/// What an `Lfo` plays. All but `RandomSteps` start at 0.
#derive(Eq)
pub(all) enum LfoShape {
  Sine
  /// Rises to 1, falls to -1 and comes back, in straight lines.
  Triangle
  /// Goes smoothly to a new random value in each cycle, and stands still for a moment when it
  /// arrives: the drift of a tape or of an analog filter.
  RandomWalk
  /// Jumps to a new random value at the start of each cycle: a sample-and-hold of noise.
  RandomSteps
}

///|
/// A wave to move something slowly, such as a cutoff or a pitch, in [-1, 1]. It is not for
/// listening to: the jumps of `RandomSteps` are not rounded, as those of an `Oscillator` are.
struct Lfo {
  shape : LfoShape
  seed : UInt32
  mut phase : UInt32
  noise : Noise
  /// The random value at the start of this cycle.
  mut from : Float
  /// The one at its end.
  mut to : Float
}

///|
/// The same `seed` gives the same random values. The other shapes do not use it.
pub fn Lfo::Lfo(shape : LfoShape, seed~ : UInt32 = 0) -> Lfo {
  let lfo = {
    shape,
    seed,
    phase: 0,
    noise: Noise(scattered(seed)),
    from: 0.0,
    to: 0.0,
  }
  lfo.reset()
  lfo
}

///|
/// Another number for each seed, so that seeds beside each other, as 1, 2 and 3 for three
/// voices, do not give values beside each other. `Noise` only adds and multiplies.
fn scattered(seed : UInt32) -> UInt32 {
  // The last step of MurmurHash3. It maps 0 to 0, so 1 is added.
  let mut bits = seed + 1
  bits = (bits ^ (bits >> 16)) * 0x85EBCA6B
  bits = (bits ^ (bits >> 13)) * 0xC2B2AE35
  bits ^ (bits >> 16)
}

///|
/// Go back to the start, also of the random values.
pub fn Lfo::reset(self : Lfo) -> Unit {
  self.phase = 0
  self.noise.reset(scattered(self.seed))
  self.from = if self.shape is RandomSteps { self.noise.tick() } else { 0.0 }
  self.to = self.noise.tick()
}

///|
/// Go on from where `source` is, which has the same shape. The two stay separate, and after a
/// `reset` each has the random values of its own seed again.
pub fn Lfo::copy_state_from(self : Lfo, source : Lfo) -> Unit {
  self.phase = source.phase
  self.noise.copy_state_from(source.noise)
  self.from = source.from
  self.to = source.to
}

///|
/// One sample, in [-1, 1]. `step` is the rate, and can be another one each time without a
/// jump. A rate below 0 counts as the same above 0.
pub fn Lfo::tick(self : Lfo, step~ : PhaseStep) -> Float {
  let { shape, phase, from, to, .. } = self
  self.phase = phase + step.units.abs().reinterpret_as_uint()
  if self.phase < phase {
    self.from = to
    self.to = self.noise.tick()
  }
  match shape {
    Sine => sample_at(Sine, phase, 0)
    Triangle => sample_at(Triangle, phase + QUARTER_TURN, 0)
    RandomWalk => {
      let way = Float::from_int((phase >> 1).reinterpret_as_int()) *
        TWO_POW_MINUS_31
      from + (to - from) * (way * way * (3.0 - 2.0 * way))
    }
    RandomSteps => from
  }
}

///|
/// Fill `output` with samples at one rate.
pub fn Lfo::fill(
  self : Lfo,
  output : MutArrayView[Float],
  step~ : PhaseStep,
) -> Unit {
  for i in 0..<output.length() {
    output[i] = self.tick(step~)
  }
}

///|
/// A wave in [-1, 1] as one in [0, 1], for what has no direction, such as a gain.
pub fn unipolar(sample : Float) -> Float {
  0.5 + 0.5 * sample
}
