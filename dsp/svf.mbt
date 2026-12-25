///|
const FLOAT_PI : Float = 3.1415927

///|
const NYQUIST_TURNS : Float = 0.5

///|
const QUARTER_RATE_TURNS : Float = 0.25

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
/// `turns` in `[0, MAX_CUTOFF_TURNS]`.
///
/// Uses Padé [5/4] on `[0, pi / 4]` and complementary-angle reduction
/// `tan(pi * f) = 1 / tan(pi * (0.5 - f))` above a quarter turn, keeping
/// relative error below `1e-6` across audible cutoffs without `Double`
/// arithmetic or trigonometric library calls.
#inline(never)
fn prewarp_cutoff_gain(turns : Float) -> Float {
  let low = turns <= QUARTER_RATE_TURNS
  let radians = FLOAT_PI * (if low { turns } else { NYQUIST_TURNS - turns })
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
/// Allocation-free `Float`-native Cytomic / TPT-ZDF state-variable filter. Its
/// cutoff comes with every sample, as an oscillator's step does.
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
/// A filter with the resonance `q` and nothing in it yet.
pub fn Svf::Svf(q~ : QFactor) -> Svf {
  // The coefficients at `turns`, 0. The first cutoff, which is above it,
  // replaces them.
  {
    turns: 0.0,
    warp: 0.0,
    damping: q.damping,
    a1: 1.0,
    a2: 0.0,
    a3: 0.0,
    band_state: 0.0,
    low_state: 0.0,
    low: 0.0,
    band: 0.0,
    high: 0.0,
  }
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
/// Take the coefficients of `cutoff`, unless it is the one of the last sample.
fn Svf::set_cutoff(self : Svf, cutoff : CutoffFrequency) -> Unit {
  let turns = cutoff.turns
  if self.turns != turns {
    self.turns = turns
    self.warp = prewarp_cutoff_gain(turns)
    self.update_coefficients()
  }
}

///|
/// Update the resonance, keeping what is in the filter.
pub fn Svf::set_q(self : Svf, q : QFactor) -> Unit {
  self.damping = q.damping
  self.update_coefficients()
}

///|
/// Filter one sample into `low`, `band` and `high`. A sample that is not
/// finite, or that takes the filter out of range, clears the state and gives
/// silence.
fn Svf::advance(self : Svf, sample : Float, cutoff : CutoffFrequency) -> Unit {
  self.set_cutoff(cutoff)
  let drive = sample - self.low_state
  let slope = self.a1 * self.band_state + self.a2 * drive
  let low = self.low_state + self.a2 * self.band_state + self.a3 * drive
  let band = self.damping * slope
  let high = sample - band - low
  let next_band_state = slope * 2.0 - self.band_state
  let next_low_state = low * 2.0 - self.low_state
  // An integrator that overflows makes the next `high` infinite or NaN.
  if high.is_finite() {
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
pub fn Svf::tick(
  self : Svf,
  sample : Float,
  cutoff~ : CutoffFrequency,
) -> SvfOutputs {
  self.advance(sample, cutoff)
  { low: self.low, band: self.band, high: self.high, }
}

///|
/// `tick`, returning only the output of `mode`.
pub fn Svf::tick_mode(
  self : Svf,
  sample : Float,
  cutoff~ : CutoffFrequency,
  mode~ : FilterMode,
) -> Float {
  self.advance(sample, cutoff)
  match mode {
    LowPass => self.low
    HighPass => self.high
    BandPass => self.band
  }
}

///|
/// Filter one block of samples in place at one cutoff, with the output of
/// `mode`.
pub fn Svf::process_in_place(
  self : Svf,
  buffer : MutArrayView[Float],
  cutoff~ : CutoffFrequency,
  mode~ : FilterMode,
) -> Unit {
  for index in 0..<buffer.length() {
    buffer[index] = self.tick_mode(buffer[index], cutoff~, mode~)
  }
}
