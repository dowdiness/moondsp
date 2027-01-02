///|
/// How a mode moves in one sample: it turns by its frequency and shrinks by its decay. Make it
/// where a control changes; a `ModalBank` only multiplies by it.
#valtype
#derive(Eq, Debug)
struct ModeStep {
  c : Float
  s : Float
}

///|
/// A mode that swings at `hz`, above 0 and below half the sample rate, and falls by 60 dB in
/// `decay_seconds`, above 0 and at most 30. Raises `InvalidMode` outside of these, and where
/// `Float` cannot hold the fall in one sample, which no audio rate comes near.
pub fn ModeStep::ModeStep(
  hz~ : Double,
  decay_seconds~ : Double,
  sample_rate : SampleRate,
) -> ModeStep raise DspValueError {
  let rate = sample_rate.hz
  guard hz > 0.0 &&
    hz < rate / 2.0 &&
    decay_seconds > 0.0 &&
    decay_seconds <= 30.0 else {
    raise InvalidMode(hz, decay_seconds)
  }
  let radius = @math.pow(0.001, 1.0 / (decay_seconds * rate))
  let turns = hz / rate
  let c = Float::from_double(radius * @trig.cosine_of_turns(turns))
  let s = Float::from_double(radius * @trig.sine_of_turns(turns))
  let (wide_c, wide_s) = (c.to_double(), s.to_double())
  guard wide_c * wide_c + wide_s * wide_s < 1.0 else {
    raise InvalidMode(hz, decay_seconds)
  }
  { c, s, }
}

///|
/// Modes that one strike sets ringing, each by itself: the sound of a plate, a bar or a bell.
///
/// What goes in pushes each mode by its strike weight, and adds to how it rings already. What
/// comes out is the sum of the modes by their pickup weights. So another strike weight changes
/// only what is struck from then on, and another pickup weight only what is heard.
///
/// A push of 1 makes a mode swing as `sin(2π hz t)`, falling from 1, so the first sample of it
/// is 0. Allocates only when constructed.
struct ModalBank {
  steps : FixedArray[ModeStep]
  strikes : FixedArray[Float]
  pickups : FixedArray[Float]
  /// Each mode as a point that goes round: `along` is what is pushed, and `across` is heard.
  along : FixedArray[Float]
  across : FixedArray[Float]
}

///|
/// A silent bank with one mode for each of `steps`. All weights are 1.
pub fn ModalBank::ModalBank(steps : ArrayView[ModeStep]) -> ModalBank {
  let count = steps.length()
  {
    steps: FixedArray::makei(count, i => steps[i]),
    strikes: FixedArray::make(count, 1.0),
    pickups: FixedArray::make(count, 1.0),
    along: FixedArray::make(count, 0.0),
    across: FixedArray::make(count, 0.0),
  }
}

///|
/// Silence all modes. Their steps and weights stay.
pub fn ModalBank::reset(self : ModalBank) -> Unit {
  self.along.fill(0.0)
  self.across.fill(0.0)
}

///|
/// Another frequency and decay for mode `index`, which goes on from where it is. Aborts if
/// there is no such mode, as do the weights.
pub fn ModalBank::set_step(
  self : ModalBank,
  index : Int32,
  step : ModeStep,
) -> Unit {
  self.steps[index] = step
}

///|
/// How much mode `index` takes of what goes in, by where the body is struck. Ignores a weight
/// that is not finite, as does `set_pickup`.
pub fn ModalBank::set_strike(
  self : ModalBank,
  index : Int32,
  weight : Float,
) -> Unit {
  if weight.is_finite() {
    self.strikes[index] = weight
  }
}

///|
/// How much of mode `index` is heard, by where the ear or the pickup is.
pub fn ModalBank::set_pickup(
  self : ModalBank,
  index : Int32,
  weight : Float,
) -> Unit {
  if weight.is_finite() {
    self.pickups[index] = weight
  }
}

///|
/// One sample. If what comes out is not finite, this gives 0 and the modes start again from
/// silence.
pub fn ModalBank::tick(self : ModalBank, push : Float) -> Float {
  let { steps, strikes, pickups, along, across, } = self
  let mut heard : Float = 0.0
  for i in 0..<steps.length() {
    let { c, s, } = steps[i]
    let (u, v) = (along[i], across[i])
    let moved = flush_denormal(s * u + c * v)
    along[i] = flush_denormal(c * u - s * v + push * strikes[i])
    across[i] = moved
    heard += pickups[i] * moved
  }
  guard push.is_finite() && heard.is_finite() else {
    self.reset()
    return 0.0
  }
  heard
}

///|
/// Strike the modes with `buffer` and put what they sound like in its place.
pub fn ModalBank::process_in_place(
  self : ModalBank,
  buffer : MutArrayView[Float],
) -> Unit {
  for i in 0..<buffer.length() {
    buffer[i] = self.tick(buffer[i])
  }
}
