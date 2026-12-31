///|
/// Lowest pitch a `Comb` resonator tunes to, in Hz (below `C2` = 65.41 Hz and
/// `A1` = 55 Hz; ~964 `Float` samples per voice at 48 kHz).
pub const COMB_MIN_PITCH_HZ : Double = 50.0

///|
/// Longest T60 decay time accepted by a `Comb` resonator, in seconds.
pub const COMB_MAX_DECAY_S : Double = 30.0

///|
/// Strict upper bound on loop feedback magnitude so runaway resonance is
/// impossible even at high pitches and long decay times.
const COMB_MAX_GAIN : Double = 0.9998

///|
/// Denormal flush threshold for comb loop state.
const COMB_NOTHING : Double = 1.0e-20

///|
/// Short per-voice tuned comb resonator (Karplus-Strong / waveguide body):
/// a fixed-capacity circular delay line with linear fractional-delay
/// interpolation and a two-point weighted-average low-pass damping filter
/// in the feedback loop.
///
/// Both the linear interpolator and the damping filter
/// `H_damp(z) = (1 - 0.5 d) + 0.5 d z⁻¹` are convex combinations of delay-line
/// samples (`|output| <= max |buffer|`), and `gain <= COMB_MAX_GAIN < 1`, so
/// the feedback loop is unconditionally `l_infinity`-contractive and BIBO-stable
/// even under arbitrary sample-rate pitch modulation. Subtracting the damping
/// filter's `0.5 d` sample phase delay from `fs / p` keeps tuning within a few
/// cents across `C2`–`C6`.
///
/// Allocates only when constructed.
struct Comb {
  buffer : FixedArray[Float]
  hz : Double
  max_pitch : Double
  mut write_pos : Int32
  mut has_wrapped : Bool
  mut damp_x1 : Double
  mut audible : Int32
  // Cached coefficients for steady-parameter blocks (avoids `pow` per sample).
  mut coeffs_ready : Bool
  mut last_pitch : Float
  mut last_decay : Float
  mut last_damp : Float
  mut int_delay : Int32
  mut frac : Double
  mut gain : Double
  mut damp_b0 : Double
  mut damp_b1 : Double
}

///|
/// Create a `Comb` resonator sized for `COMB_MIN_PITCH_HZ` at `sample_rate`.
pub fn Comb::Comb(sample_rate : SampleRate) -> Comb {
  let hz = sample_rate.hz
  let capacity = (hz / COMB_MIN_PITCH_HZ).ceil().to_int().max(4) + 4
  {
    buffer: FixedArray::make(capacity, 0.0),
    hz,
    max_pitch: (hz * 0.25).max(COMB_MIN_PITCH_HZ),
    write_pos: 0,
    has_wrapped: false,
    damp_x1: 0.0,
    audible: 0,
    coeffs_ready: false,
    last_pitch: 0.0,
    last_decay: 0.0,
    last_damp: 0.0,
    int_delay: 1,
    frac: 0.0,
    gain: 0.0,
    damp_b0: 1.0,
    damp_b1: 0.0,
  }
}

///|
/// Clear delay and filter state in constant time without allocating.
/// Unwritten buffer slots read as silence.
pub fn Comb::reset(self : Comb) -> Unit {
  self.write_pos = 0
  self.has_wrapped = false
  self.damp_x1 = 0.0
  self.audible = 0
  self.coeffs_ready = false
}

///|
/// Whether nothing audible remains in the comb loop.
pub fn Comb::is_silent(self : Comb) -> Bool {
  self.audible == 0
}

///|
/// Maximum integer delay capacity in samples.
pub fn Comb::max_delay_samples(self : Comb) -> Int32 {
  self.buffer.length()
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
/// Update cached tuning, interpolation, damping, and loop-gain coefficients.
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
  let p = if pitch_hz.is_finite() {
    pitch_hz.to_double().max(COMB_MIN_PITCH_HZ).min(self.max_pitch)
  } else {
    COMB_MIN_PITCH_HZ
  }
  let d = if damp.is_finite() {
    damp.to_double().max(0.0).min(1.0)
  } else {
    0.0
  }
  let dec = if decay_s.is_finite() {
    decay_s.to_double().max(0.0).min(COMB_MAX_DECAY_S)
  } else {
    0.0
  }
  let b1 = 0.5 * d
  self.damp_b1 = b1
  self.damp_b0 = 1.0 - b1
  // Subtract the damping filter's 0.5*d phase delay so total loop delay = fs / p.
  let total_delay = self.hz / p - b1
  let max_int = self.buffer.length() - 2
  let int_delay = total_delay.floor().to_int().max(1).min(max_int)
  self.int_delay = int_delay
  self.frac = (total_delay - int_delay.to_double()).max(0.0).min(1.0)
  self.gain = Comb::loop_gain(p, dec)
}

///|
/// Process one exciter sample through the tuned comb resonator.
///
/// Out-of-range or non-finite parameters are clamped to safe bounds so the
/// feedback loop never produces NaN, Inf, or runaway resonance.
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
  let cap = self.buffer.length()
  let mut pos0 = self.write_pos - self.int_delay
  if pos0 < 0 {
    pos0 += cap
  }
  let pos1 = if pos0 == 0 { cap - 1 } else { pos0 - 1 }
  let s0 = if self.has_wrapped || pos0 < self.write_pos {
    self.buffer[pos0].to_double()
  } else {
    0.0
  }
  let s1 = if self.has_wrapped || pos1 < self.write_pos {
    self.buffer[pos1].to_double()
  } else {
    0.0
  }
  let delayed = s0 + self.frac * (s1 - s0)
  let damped = self.damp_b0 * delayed + self.damp_b1 * self.damp_x1
  self.damp_x1 = delayed
  let x = if input.is_finite() { input.to_double() } else { 0.0 }
  let out = x + damped * self.gain
  let out_f : Float = if out.abs() < COMB_NOTHING {
    0.0
  } else {
    Float::from_double(out)
  }
  self.buffer[self.write_pos] = out_f
  self.write_pos += 1
  if self.write_pos >= cap {
    self.write_pos = 0
    self.has_wrapped = true
  }
  // Hold the audible window for the full buffer capacity (+1 for `damp_x1`)
  // so dropping pitch mid-tail cannot cause premature silence detection.
  if is_audible(out_f) {
    self.audible = cap + 1
  } else if self.audible > 0 {
    self.audible -= 1
  }
  out_f
}
