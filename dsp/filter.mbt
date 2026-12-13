///|
/// Supported biquad response shapes for the Phase 1 filter primitive.
#derive(Eq)
pub(all) enum BiquadMode {
  LowPass
  HighPass
  BandPass
}

///|
pub extend BiquadMode with Eq::{not_equal, equal}

///|
/// Stateful biquad filter using Direct Form II Transposed processing.
pub struct Biquad {
  priv mut mode : BiquadMode
  priv mut cutoff : CutoffFrequency
  priv mut q : QFactor
  priv mut b0 : Double
  priv mut b1 : Double
  priv mut b2 : Double
  priv mut a1 : Double
  priv mut a2 : Double
  priv mut z1 : Double
  priv mut z2 : Double
}

///|
/// Create a configured biquad filter with zeroed delay state.
pub fn Biquad::Biquad(
  mode~ : BiquadMode,
  cutoff~ : CutoffFrequency,
  q~ : QFactor,
) -> Biquad {
  let filter = {
    mode,
    cutoff,
    q,
    b0: 0.0,
    b1: 0.0,
    b2: 0.0,
    a1: 0.0,
    a2: 0.0,
    z1: 0.0,
    z2: 0.0,
  }
  filter.recompute_coefficients()
  filter
}

///|
/// Clear the filter delay state without changing the current coefficients.
pub fn Biquad::reset(self : Biquad) -> Unit {
  self.z1 = 0.0
  self.z2 = 0.0
}

///|
/// Copy the filter delay state while retaining destination coefficients.
pub fn Biquad::copy_state_from(self : Biquad, source : Biquad) -> Unit {
  self.z1 = source.z1
  self.z2 = source.z2
}

///|
/// A biquad cutoff frequency at a sample rate: above 0 and below the
/// Nyquist frequency, held as cycles per sample.
#valtype
pub struct CutoffFrequency {
  priv turns : Double
}

///|
pub fn CutoffFrequency::hz(
  hz : Double,
  sample_rate : SampleRate,
) -> CutoffFrequency raise DspValueError {
  guard CutoffFrequency::is_valid(hz, sample_rate) else {
    raise InvalidCutoffFrequency(hz)
  }
  { turns: hz / sample_rate.hz(), }
}

///|
/// `CutoffFrequency::hz(hz, sample_rate)` for `hz` known to be in range,
/// without raising; aborts otherwise.
pub fn CutoffFrequency::assume_valid_hz(
  hz : Double,
  sample_rate : SampleRate,
) -> CutoffFrequency {
  guard CutoffFrequency::is_valid(hz, sample_rate) else {
    abort("not a cutoff frequency")
  }
  { turns: hz / sample_rate.hz(), }
}

///|
/// Whether `CutoffFrequency::hz(hz, sample_rate)` accepts `hz`.
pub fn CutoffFrequency::is_valid(hz : Double, sample_rate : SampleRate) -> Bool {
  hz > 0.0 && hz < sample_rate.hz() * 0.5
}

///|
/// A biquad resonance: finite and above 0, with a finite reciprocal, so
/// every coefficient `Biquad::configure` derives from it is finite.
#valtype
pub struct QFactor {
  priv q : Double
}

///|
pub fn QFactor::QFactor(q : Double) -> QFactor raise DspValueError {
  guard QFactor::is_valid(q) else { raise InvalidQFactor(q) }
  { q, }
}

///|
/// `QFactor(q)` for `q` known to be accepted, without raising; aborts
/// otherwise.
pub fn QFactor::assume_valid(q : Double) -> QFactor {
  guard QFactor::is_valid(q) else { abort("not a Q factor") }
  { q, }
}

///|
/// Whether `QFactor(q)` accepts `q`.
pub fn QFactor::is_valid(q : Double) -> Bool {
  is_finite_positive(q) && is_finite(1.0 / q)
}

///|
fn Biquad::recompute_coefficients(self : Biquad) -> Unit {
  // The cutoff is below Nyquist, so w0 < π.
  let w0 = 2.0 * @math.PI * self.cutoff.turns
  let cos_w0 = @trig.cos(w0)
  let alpha = @trig.sin(w0) / (2.0 * self.q.q)
  let a0 = 1.0 + alpha

  let b0 = match self.mode {
    LowPass => (1.0 - cos_w0) * 0.5
    HighPass => (1.0 + cos_w0) * 0.5
    BandPass => alpha
  }
  let b1 = match self.mode {
    LowPass => 1.0 - cos_w0
    HighPass => -(1.0 + cos_w0)
    BandPass => 0.0
  }
  let b2 = match self.mode {
    LowPass => (1.0 - cos_w0) * 0.5
    HighPass => (1.0 + cos_w0) * 0.5
    BandPass => -alpha
  }
  let a1 = -2.0 * cos_w0
  let a2 = 1.0 - alpha
  let inv_a0 = 1.0 / a0

  self.b0 = b0 * inv_a0
  self.b1 = b1 * inv_a0
  self.b2 = b2 * inv_a0
  self.a1 = a1 * inv_a0
  self.a2 = a2 * inv_a0
}

///|
/// Update response mode, cutoff, and resonance together, recomputing
/// coefficients once.
pub fn Biquad::configure(
  self : Biquad,
  mode~ : BiquadMode,
  cutoff~ : CutoffFrequency,
  q~ : QFactor,
) -> Unit {
  if self.mode == mode && self.cutoff.turns == cutoff.turns && self.q.q == q.q {
    return
  }
  self.mode = mode
  self.cutoff = cutoff
  self.q = q
  self.recompute_coefficients()
}

///|
/// Update the filter response mode, preserving cutoff, resonance, and delay
/// state.
pub fn Biquad::set_mode(self : Biquad, mode : BiquadMode) -> Unit {
  if self.mode == mode {
    return
  }
  self.mode = mode
  self.recompute_coefficients()
}

///|
/// Update the filter cutoff frequency, preserving mode, resonance, and delay
/// state.
pub fn Biquad::set_cutoff(self : Biquad, cutoff : CutoffFrequency) -> Unit {
  if self.cutoff.turns == cutoff.turns {
    return
  }
  self.cutoff = cutoff
  self.recompute_coefficients()
}

///|
/// Update the filter resonance, preserving mode, cutoff, and delay state.
pub fn Biquad::set_q(self : Biquad, q : QFactor) -> Unit {
  if self.q.q == q.q {
    return
  }
  self.q = q
  self.recompute_coefficients()
}

///|
/// Filter one input sample and advance the internal delay state.
pub fn Biquad::tick(self : Biquad, sample : Float) -> Float {
  let input = sample.to_double()
  let output = self.b0 * input + self.z1
  let result = Float::from_double(output)
  if result.is_nan() || result.is_inf() {
    self.reset()
    return result
  }
  self.z1 = self.b1 * input - self.a1 * output + self.z2
  self.z2 = self.b2 * input - self.a2 * output
  result
}

///|
/// Filter one block of samples in place.
pub fn Biquad::process_in_place(
  self : Biquad,
  buffer : MutArrayView[Float],
) -> Unit {
  for index in 0..<buffer.length() {
    buffer[index] = self.tick(buffer[index])
  }
}
