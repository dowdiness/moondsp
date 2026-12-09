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
  priv mut b0 : Double
  priv mut b1 : Double
  priv mut b2 : Double
  priv mut a1 : Double
  priv mut a2 : Double
  priv mut z1 : Double
  priv mut z2 : Double
}

///|
/// Create a new biquad filter with zeroed state and coefficients, which
/// pass nothing until `update`.
pub fn Biquad::Biquad() -> Biquad {
  { b0: 0.0, b1: 0.0, b2: 0.0, a1: 0.0, a2: 0.0, z1: 0.0, z2: 0.0, }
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
pub fn CutoffFrequency::CutoffFrequency(
  hz : Double,
  sample_rate : SampleRate,
) -> CutoffFrequency raise DspValueError {
  guard is_cutoff_frequency(hz, sample_rate) else {
    raise InvalidCutoffFrequency(hz)
  }
  { turns: hz / sample_rate.hz(), }
}

///|
/// `CutoffFrequency(hz, sample_rate)` for `hz` known to be in range, without
/// raising; aborts otherwise.
pub fn CutoffFrequency::or_abort(
  hz : Double,
  sample_rate : SampleRate,
) -> CutoffFrequency {
  guard is_cutoff_frequency(hz, sample_rate) else {
    abort("not a cutoff frequency")
  }
  { turns: hz / sample_rate.hz(), }
}

///|
/// Whether `CutoffFrequency(hz, sample_rate)` accepts `hz`.
pub fn is_cutoff_frequency(hz : Double, sample_rate : SampleRate) -> Bool {
  hz > 0.0 && hz < sample_rate.hz() * 0.5
}

///|
/// A biquad resonance: finite and above 0, with a finite reciprocal, so
/// every coefficient `Biquad::update` derives from it is finite.
#valtype
pub struct QFactor {
  priv q : Double
}

///|
pub fn QFactor::QFactor(q : Double) -> QFactor raise DspValueError {
  guard is_q_factor(q) else { raise InvalidQFactor(q) }
  { q, }
}

///|
/// `QFactor(q)` for `q` known to be accepted, without raising; aborts
/// otherwise.
pub fn QFactor::or_abort(q : Double) -> QFactor {
  guard is_q_factor(q) else { abort("not a Q factor") }
  { q, }
}

///|
/// Whether `QFactor(q)` accepts `q`.
pub fn is_q_factor(q : Double) -> Bool {
  is_finite_positive(q) && is_finite(1.0 / q)
}

///|
/// Recalculate filter coefficients for the given mode, cutoff, and resonance.
pub fn Biquad::update(
  self : Biquad,
  mode : BiquadMode,
  cutoff : CutoffFrequency,
  q : QFactor,
) -> Unit {
  // The cutoff is below Nyquist, so w0 < π.
  let w0 = 2.0 * @math.PI * cutoff.turns
  let cos_w0 = @trig.cos(w0)
  let alpha = @trig.sin(w0) / (2.0 * q.q)
  let a0 = 1.0 + alpha

  let b0 = match mode {
    LowPass => (1.0 - cos_w0) * 0.5
    HighPass => (1.0 + cos_w0) * 0.5
    BandPass => alpha
  }
  let b1 = match mode {
    LowPass => 1.0 - cos_w0
    HighPass => -(1.0 + cos_w0)
    BandPass => 0.0
  }
  let b2 = match mode {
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
/// Filter one input sample and advance the internal delay state. A sample
/// that makes the output or the state non-finite comes out non-finite (the
/// output, or else the state value that overflowed) and clears the delay
/// state, keeping the coefficients.
pub fn Biquad::tick(self : Biquad, input : Double) -> Double {
  let output = self.b0 * input + self.z1
  let next_z1 = self.b1 * input - self.a1 * output + self.z2
  let next_z2 = self.b2 * input - self.a2 * output
  if is_finite(output) && is_finite(next_z1) && is_finite(next_z2) {
    self.z1 = next_z1
    self.z2 = next_z2
    return output
  }
  self.reset()
  if !is_finite(output) {
    output
  } else if !is_finite(next_z1) {
    next_z1
  } else {
    next_z2
  }
}

///|
pub fn Biquad::tick_float(self : Biquad, input : Float) -> Float {
  let output = Float::from_double(self.tick(input.to_double()))
  if !is_finite(output.to_double()) {
    self.reset()
  }
  output
}

///|
/// Filter one block of samples in place.
pub fn Biquad::process(
  self : Biquad,
  context : DspContext,
  buffer : AudioBuffer,
) -> Unit {
  let sample_count = effective_sample_count(context, buffer)
  if sample_count <= 0 {
    buffer.fill(0.0)
    return
  }

  for index = 0; index < sample_count; index = index + 1 {
    buffer.set(index, self.tick_float(buffer.get(index)))
  }

  for index = sample_count; index < buffer.length(); index = index + 1 {
    buffer.set(index, 0.0)
  }
}
