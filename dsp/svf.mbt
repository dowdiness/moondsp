///|
const FLOAT_PI : Float = 3.1415927

///|
const NYQUIST_TURNS : Float = 0.5

///|
const QUARTER_RATE_TURNS : Float = 0.25

///|
/// Upper bound on normalized cutoff frequency (cycles/sample) for `Svf`,
/// safely below Nyquist (`0.5`) so `tan(pi * f)` stays well-conditioned in `Float`.
const MAX_SVF_CUTOFF_TURNS : Float = 0.49

///|
/// Lower bound on a cutoff that moves (about 10 Hz at 48 kHz). At 0 the
/// integrators would hold what they have, and the filter would never be silent
/// again.
const MIN_MOVING_CUTOFF_TURNS : Float = 0.0002

///|
/// Lower bound on `Q` in `Float` so damping `1 / Q` stays finite and bounded.
const MIN_SVF_Q : Float = 1.0e-4

///|
/// Maximum damping `1 / MIN_SVF_Q`.
const MAX_SVF_DAMPING : Float = 1.0e4

///|
/// Threshold below which integrator states are flushed to `0.0` to prevent
/// binary32 subnormal (denormal) slowdowns on silence tails.
const DENORMAL_FLUSH_THRESHOLD : Float = 1.0e-20

///|
/// Flush tiny/subnormal `Float` state values to `0.0`.
fn flush_denormal(value : Float) -> Float {
  if value.abs() < DENORMAL_FLUSH_THRESHOLD {
    0.0
  } else {
    value
  }
}

///|
/// Pure `Float` pre-warped bilinear cutoff gain `g = tan(pi * turns)` for
/// `turns` in `[0, MAX_SVF_CUTOFF_TURNS]`.
///
/// Uses Padé [5/4] on `[0, pi / 4]` and complementary-angle reduction
/// `tan(pi * f) = 1 / tan(pi * (0.5 - f))` above a quarter turn, keeping
/// relative error below `1e-6` across audible cutoffs without `Double`
/// arithmetic or trigonometric library calls.
#inline(never)
fn prewarp_cutoff_gain(turns : Float) -> Float {
  guard turns > 0.0 else { return 0.0 }
  let clamped = if turns > MAX_SVF_CUTOFF_TURNS {
    MAX_SVF_CUTOFF_TURNS
  } else {
    turns
  }
  let low = clamped <= QUARTER_RATE_TURNS
  let radians = FLOAT_PI * (if low { clamped } else { NYQUIST_TURNS - clamped })
  let sq = radians * radians
  // Both parts stay here: a pair of them would be an object on Wasm-GC, and a
  // moving cutoff comes here every sample.
  let numerator = radians * (sq * (sq - 105.0) + 945.0)
  let denominator = sq * (sq * 15.0 - 420.0) + 945.0
  if low {
    numerator / denominator
  } else {
    denominator / numerator
  }
}

///|
/// Convert a validated `QFactor` to bounded `Float` SVF damping `1 / Q`.
fn damping_from_q(q : QFactor) -> Float {
  let q_value = Float::from_double(q.q)
  if q_value <= MIN_SVF_Q {
    MAX_SVF_DAMPING
  } else {
    1.0 / q_value
  }
}

///|
/// Compile-time band selector for monomorphized `Svf` block processing.
priv trait SvfBand {
  fn extract(Self, sample : Float, damping : Float, low : Float, band : Float) -> Float
}

///|
priv struct LowPassBand {}

///|
priv struct BandPassBand {}

///|
priv struct HighPassBand {}

///|
impl SvfBand for LowPassBand with fn extract(
  _self,
  _sample,
  _damping,
  low,
  _band,
) {
  low
}

///|
impl SvfBand for BandPassBand with fn extract(
  _self,
  _sample,
  _damping,
  _low,
  band,
) {
  band
}

///|
impl SvfBand for HighPassBand with fn extract(_self, sample, damping, low, band) {
  sample - damping * band - low
}

///|
/// Simultaneous low-pass, band-pass, and high-pass outputs from one `Svf` tick.
#valtype
#derive(Eq, Debug)
pub struct SvfOutputs {
  low : Float
  band : Float
  high : Float
}

///|
/// Allocation-free `Float`-native Cytomic / TPT-ZDF state-variable filter.
/// Every tick computes low-pass, band-pass, and high-pass outputs simultaneously
/// from the same integrator state, remaining stable under rapid per-sample
/// cutoff and resonance modulation without `Double` arithmetic or trig calls.
pub struct Svf {
  priv mut warp : Float
  priv mut damping : Float
  priv mut a1 : Float
  priv mut a2 : Float
  priv mut a3 : Float
  priv mut band_state : Float
  priv mut low_state : Float
}

///|
#inline(never)
fn Svf::update_coefficients(self : Svf) -> Unit {
  let warp = self.warp
  let a1 : Float = 1.0 / (1.0 + warp * (warp + self.damping))
  let a2 = warp * a1
  let a3 = warp * a2
  self.a1 = a1
  self.a2 = a2
  self.a3 = a3
}

///|
/// Create a configured TPT-ZDF state-variable filter with zeroed integrator state.
pub fn Svf::Svf(cutoff~ : CutoffFrequency, q~ : QFactor) -> Svf {
  let svf = {
    warp: prewarp_cutoff_gain(Float::from_double(cutoff.turns)),
    damping: damping_from_q(q),
    a1: 0.0,
    a2: 0.0,
    a3: 0.0,
    band_state: 0.0,
    low_state: 0.0,
  }
  svf.update_coefficients()
  svf
}

///|
/// Clear the filter integrator state without changing the current coefficients.
pub fn Svf::reset(self : Svf) -> Unit {
  self.band_state = 0.0
  self.low_state = 0.0
}

///|
/// Copy the filter integrator state while retaining destination coefficients.
pub fn Svf::copy_state_from(self : Svf, source : Svf) -> Unit {
  self.band_state = source.band_state
  self.low_state = source.low_state
}

///|
/// Update cutoff and resonance together, recomputing coefficients once.
pub fn Svf::configure(
  self : Svf,
  cutoff~ : CutoffFrequency,
  q~ : QFactor,
) -> Unit {
  self.warp = prewarp_cutoff_gain(Float::from_double(cutoff.turns))
  self.damping = damping_from_q(q)
  self.update_coefficients()
}

///|
/// Update the cutoff frequency, preserving resonance and integrator state.
pub fn Svf::set_cutoff(self : Svf, cutoff : CutoffFrequency) -> Unit {
  self.warp = prewarp_cutoff_gain(Float::from_double(cutoff.turns))
  self.update_coefficients()
}

///|
/// Update the resonance, preserving cutoff and integrator state.
pub fn Svf::set_q(self : Svf, q : QFactor) -> Unit {
  self.damping = damping_from_q(q)
  self.update_coefficients()
}

///|
/// Filter one input sample and return simultaneous low-pass, band-pass, and
/// high-pass outputs. Resets state and returns zeros on non-finite input/output.
pub fn Svf::tick(self : Svf, sample : Float) -> SvfOutputs {
  guard sample.is_finite() else {
    self.reset()
    return { low: 0.0, band: 0.0, high: 0.0, }
  }
  let drive = sample - self.low_state
  let band = self.a1 * self.band_state + self.a2 * drive
  let low = self.low_state + self.a2 * self.band_state + self.a3 * drive
  let high = sample - self.damping * band - low
  let next_band_state = band * 2.0 - self.band_state
  let next_low_state = low * 2.0 - self.low_state
  guard band.is_finite() &&
    low.is_finite() &&
    high.is_finite() &&
    next_band_state.is_finite() &&
    next_low_state.is_finite() else {
    self.reset()
    return { low: 0.0, band: 0.0, high: 0.0, }
  }
  self.band_state = flush_denormal(next_band_state)
  self.low_state = flush_denormal(next_low_state)
  { low, band, high, }
}

///|
impl SvfBand for BiquadMode with fn extract(self, sample, damping, low, band) {
  match self {
    LowPass => low
    HighPass => sample - damping * band - low
    // A biquad's band-pass is 1 at the cutoff, whatever the resonance.
    BandPass => damping * band
  }
}

///|
/// Filter one sample at a cutoff given as a fraction of the sample rate, which
/// may be another one every sample. The response is that of `Biquad` in `mode`.
/// Cutoffs go from 0.0002 to 0.49 of the sample rate, and one outside plays at
/// the nearest end. NaN plays at the lowest.
pub fn Svf::tick_at(
  self : Svf,
  sample : Float,
  mode~ : BiquadMode,
  cutoff_turns~ : Float,
) -> Float {
  self.warp = prewarp_cutoff_gain(
    if cutoff_turns > MIN_MOVING_CUTOFF_TURNS {
      cutoff_turns
    } else {
      MIN_MOVING_CUTOFF_TURNS
    },
  )
  self.update_coefficients()
  self.tick_band(sample, mode)
}

///|
/// One sample of the output `selector` takes. Resets on a value that is not
/// finite.
fn[B : SvfBand] Svf::tick_band(
  self : Svf,
  sample : Float,
  selector : B,
) -> Float {
  guard sample.is_finite() else {
    self.reset()
    return 0.0
  }
  let drive = sample - self.low_state
  let band = self.a1 * self.band_state + self.a2 * drive
  let low = self.low_state + self.a2 * self.band_state + self.a3 * drive
  let output = selector.extract(sample, self.damping, low, band)
  let next_band_state = band * 2.0 - self.band_state
  let next_low_state = low * 2.0 - self.low_state
  guard output.is_finite() &&
    next_band_state.is_finite() &&
    next_low_state.is_finite() else {
    self.reset()
    return 0.0
  }
  self.band_state = flush_denormal(next_band_state)
  self.low_state = flush_denormal(next_low_state)
  output
}

///|
fn[B : SvfBand] Svf::process_band(
  self : Svf,
  buffer : MutArrayView[Float],
  selector : B,
) -> Unit {
  for index in 0..<buffer.length() {
    buffer[index] = self.tick_band(buffer[index], selector)
  }
}

///|
/// Filter one block of samples in place using the low-pass output.
pub fn Svf::process_low_pass(self : Svf, buffer : MutArrayView[Float]) -> Unit {
  self.process_band(buffer, LowPassBand::{ })
}

///|
/// Filter one block of samples in place using the band-pass output.
pub fn Svf::process_band_pass(self : Svf, buffer : MutArrayView[Float]) -> Unit {
  self.process_band(buffer, BandPassBand::{ })
}

///|
/// Filter one block of samples in place using the high-pass output.
pub fn Svf::process_high_pass(self : Svf, buffer : MutArrayView[Float]) -> Unit {
  self.process_band(buffer, HighPassBand::{ })
}
