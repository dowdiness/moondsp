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
/// Lower bound on a cutoff that a signal moves.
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
/// Simultaneous low-pass, band-pass, and high-pass outputs from one `Svf` tick.
/// Together they are the input.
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
  priv mut turns : Float
  priv mut warp : Float
  priv mut damping : Float
  priv mut a1 : Float
  priv mut a2 : Float
  priv mut a3 : Float
  priv mut band_state : Float
  priv mut low_state : Float
  // What the latest sample gave. An object of the three would be allocated
  // every sample on Wasm-GC.
  priv mut low : Float
  priv mut band : Float
  priv mut high : Float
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
  let turns = Float::from_double(cutoff.turns)
  let svf = {
    turns,
    warp: prewarp_cutoff_gain(turns),
    damping: damping_from_q(q),
    a1: 0.0,
    a2: 0.0,
    a3: 0.0,
    band_state: 0.0,
    low_state: 0.0,
    low: 0.0,
    band: 0.0,
    high: 0.0,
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
/// Update the cutoff frequency, preserving resonance and integrator state. The
/// cutoff it already has costs nothing.
pub fn Svf::set_cutoff(self : Svf, cutoff : CutoffFrequency) -> Unit {
  let turns = Float::from_double(cutoff.turns)
  if self.turns != turns {
    self.turns = turns
    self.warp = prewarp_cutoff_gain(turns)
    self.update_coefficients()
  }
}

///|
/// Update the resonance, preserving cutoff and integrator state.
pub fn Svf::set_q(self : Svf, q : QFactor) -> Unit {
  self.damping = damping_from_q(q)
  self.update_coefficients()
}

///|
/// Filter one sample into `low`, `band` and `high`. A sample that is not
/// finite, or that takes the filter out of range, clears the state and gives
/// silence.
fn Svf::advance(self : Svf, sample : Float) -> Unit {
  let drive = sample - self.low_state
  let slope = self.a1 * self.band_state + self.a2 * drive
  let low = self.low_state + self.a2 * self.band_state + self.a3 * drive
  let band = self.damping * slope
  let high = sample - band - low
  let next_band_state = slope * 2.0 - self.band_state
  let next_low_state = low * 2.0 - self.low_state
  if high.is_finite() &&
    next_band_state.is_finite() &&
    next_low_state.is_finite() {
    self.band_state = flush_denormal(next_band_state)
    self.low_state = flush_denormal(next_low_state)
    self.low = low
    self.band = band
    self.high = high
  } else {
    self.reset()
    self.low = 0.0
    self.band = 0.0
    self.high = 0.0
  }
}

///|
/// Filter one sample and return all three outputs. A sample that is not finite,
/// or that takes the filter out of range, clears the state and gives silence.
pub fn Svf::tick(self : Svf, sample : Float) -> SvfOutputs {
  self.advance(sample)
  { low: self.low, band: self.band, high: self.high, }
}

///|
/// `tick`, returning only the output of `mode`.
pub fn Svf::tick_mode(self : Svf, sample : Float, mode : BiquadMode) -> Float {
  self.advance(sample)
  match mode {
    LowPass => self.low
    HighPass => self.high
    BandPass => self.band
  }
}

///|
/// Filter one block of samples in place with the output of `mode`.
pub fn Svf::process_in_place(
  self : Svf,
  buffer : MutArrayView[Float],
  mode~ : BiquadMode,
) -> Unit {
  for index in 0..<buffer.length() {
    buffer[index] = self.tick_mode(buffer[index], mode)
  }
}
