///|
/// Lowest pitch that a `Comb` resonator is tuned to, in Hz.
pub const COMB_MIN_PITCH_HZ : Double = 20.0

///|
/// Longest T60 decay time accepted by a `Comb` resonator, in seconds.
pub const COMB_MAX_DECAY_S : Double = 30.0

///|
/// Below 1, so that no pitch and decay make it ring for ever.
const COMB_MAX_GAIN : Double = 0.9998

///|
/// Denormal flush threshold for comb loop state.
const COMB_NOTHING : Double = 1.0e-20

///|
/// A tuned comb resonator (a Karplus-Strong string): what goes in comes back after each
/// turn of the pitch, a little quieter and darker.
///
/// A turn is `fs / pitch` samples, which is seldom a whole number. It is read as an average
/// of the three samples around it, whose weights have two properties at every pitch:
///
/// - Their mean delay is the turn, so the pitch is right.
/// - Their variance is `0.25 + 0.25 * damp`. That is what high tones lose by in each turn, so
///   it does not depend on how near the turn is to a whole sample, and neighbouring notes
///   ring alike.
///
/// 0.25 is the least variance that every turn can have without a negative weight, and with 0.5
/// the highest tone is gone after one turn. As the weights add up to 1 and none is negative,
/// and the gain is below 1, the loop never gets louder, also while the pitch moves.
///
/// Allocates only when constructed.
struct Comb {
  buffer : FixedArray[Float]
  hz : Double
  mut write_pos : Int32
  mut has_wrapped : Bool
  mut audible : Int32
  // What the last parameters came to (avoids `pow` per sample).
  mut coeffs_ready : Bool
  mut last_pitch : Float
  mut last_decay : Float
  mut last_damp : Float
  mut delay : Int32
  // Weights of the samples `delay - 1`, `delay` and `delay + 1` ago, with the gain.
  mut sooner : Double
  mut middle : Double
  mut later : Double
}

///|
/// Create a `Comb` resonator sized for `COMB_MIN_PITCH_HZ` at `sample_rate`.
pub fn Comb::Comb(sample_rate : SampleRate) -> Comb {
  let hz = sample_rate.hz
  {
    // The latest sample read is less than 1.5 samples before the longest turn.
    buffer: FixedArray::make((hz / COMB_MIN_PITCH_HZ).ceil().to_int() + 2, 0.0),
    hz,
    write_pos: 0,
    has_wrapped: false,
    audible: 0,
    coeffs_ready: false,
    last_pitch: 0.0,
    last_decay: 0.0,
    last_damp: 0.0,
    delay: 2,
    sooner: 0.0,
    middle: 0.0,
    later: 0.0,
  }
}

///|
/// Clear all state in constant time without allocating.
/// Unwritten buffer slots read as silence.
pub fn Comb::reset(self : Comb) -> Unit {
  self.write_pos = 0
  self.has_wrapped = false
  self.audible = 0
  self.coeffs_ready = false
}

///|
/// Whether nothing audible remains in the comb loop.
pub fn Comb::is_silent(self : Comb) -> Bool {
  self.audible == 0
}

///|
/// Per-cycle feedback gain for a comb loop at `pitch_hz` with T60 `decay_s`,
/// clamped below unity so runaway resonance is impossible.
pub fn Comb::loop_gain(pitch_hz : Double, decay_s : Double) -> Double {
  if decay_s <= 0.0 {
    0.0
  } else {
    @math.pow(10.0, -3.0 / (pitch_hz * decay_s)).min(COMB_MAX_GAIN)
  }
}

///|
/// Set the delay and the weights.
fn Comb::update_coeffs(
  self : Comb,
  pitch_hz : Float,
  decay_s : Float,
  damp : Float,
) -> Unit {
  self.coeffs_ready = true
  self.last_pitch = pitch_hz
  self.last_decay = decay_s
  self.last_damp = damp
  let pitch = within(pitch_hz, COMB_MIN_PITCH_HZ, self.hz * 0.25)
  let decay = within(decay_s, 0.0, COMB_MAX_DECAY_S)
  let variance = 0.25 + 0.25 * within(damp, 0.0, 1.0)
  let turn = self.hz / pitch
  let whole = (turn + 0.5).floor()
  let rest = turn - whole
  let sides = variance + rest * rest
  let gain = Comb::loop_gain(pitch, decay)
  self.delay = whole.to_int()
  self.sooner = 0.5 * (sides - rest) * gain
  self.middle = (1.0 - sides) * gain
  self.later = 0.5 * (sides + rest) * gain
}

///|
/// `value` or the nearest end, and `least` if it is no finite number.
fn within(value : Float, least : Double, most : Double) -> Double {
  if value.is_finite() {
    value.to_double().max(least).min(most)
  } else {
    least
  }
}

///|
/// What came out `delay` samples ago.
fn Comb::past(self : Comb, delay : Int32) -> Double {
  let place = self.write_pos - delay
  if place >= 0 {
    self.buffer[place].to_double()
  } else if self.has_wrapped {
    self.buffer[place + self.buffer.length()].to_double()
  } else {
    0.0
  }
}

///|
/// Process one sample through the resonator.
///
/// Out-of-range or non-finite parameters are held at the nearest end, so the
/// loop never produces NaN, Inf, or runaway resonance.
pub fn Comb::tick(
  self : Comb,
  input : Float,
  pitch_hz~ : Float,
  decay_s~ : Float,
  damp~ : Float,
) -> Float {
  if !self.coeffs_ready ||
    pitch_hz != self.last_pitch ||
    decay_s != self.last_decay ||
    damp != self.last_damp {
    self.update_coeffs(pitch_hz, decay_s, damp)
  }
  let back = self.sooner * self.past(self.delay - 1) +
    self.middle * self.past(self.delay) +
    self.later * self.past(self.delay + 1)
  let x = if input.is_finite() { input.to_double() } else { 0.0 }
  let out = x + back
  let out_f : Float = if out.abs() < COMB_NOTHING {
    0.0
  } else {
    Float::from_double(out)
  }
  self.buffer[self.write_pos] = out_f
  self.write_pos += 1
  if self.write_pos >= self.buffer.length() {
    self.write_pos = 0
    self.has_wrapped = true
  }
  // A pitch that falls can still reach the oldest sample.
  if is_audible(out_f) {
    self.audible = self.buffer.length()
  } else if self.audible > 0 {
    self.audible -= 1
  }
  out_f
}
