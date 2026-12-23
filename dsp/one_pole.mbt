///|
/// A validated parameter that determines a 1-pole filter's per-sample step
/// share. Sealed to `dsp` and implemented for `CutoffFrequency` and
/// `SmoothingTime`.
pub trait OnePoleRate {
  fn one_pole_share(Self) -> Float
}

///|
/// Pure `Float` Padé [3/3] approximation of `1 - exp(-2 * pi * turns)` for
/// `turns` in `[0, 0.5]`, avoiding cancellation near 0 and avoiding `Double`
/// or `@math.exp` on the audio path.
#inline(never)
fn one_pole_share_from_turns(turns : Float) -> Float {
  guard turns > 0.0 else { return 0.0 }
  let clamped = if turns > NYQUIST_TURNS { NYQUIST_TURNS } else { turns }
  let half_angle = FLOAT_PI * clamped
  let sq = half_angle * half_angle
  let even_terms = sq * 12.0 + 120.0
  let odd_terms = half_angle * (sq + 60.0)
  let denominator = even_terms + odd_terms
  // By AM-GM (4ab <= (a + b)^2) with positive terms, the result lies in (0, 1].
  even_terms * odd_terms * 4.0 / (denominator * denominator)
}

///|
pub impl OnePoleRate for SmoothingTime with fn one_pole_share(self) {
  self.share
}

///|
pub impl OnePoleRate for CutoffFrequency with fn one_pole_share(self) {
  one_pole_share_from_turns(Float::from_double(self.turns))
}

///|
/// Lightweight allocation-free `Float` 1-pole low-pass filter.
pub struct OnePoleLowPass {
  priv mut share : Float
  priv mut smoothed : Float
}

///|
/// Create a 1-pole low-pass filter from a `CutoffFrequency` or `SmoothingTime`.
pub fn[R : OnePoleRate] OnePoleLowPass::OnePoleLowPass(
  rate : R,
) -> OnePoleLowPass {
  { share: rate.one_pole_share(), smoothed: 0.0, }
}

///|
/// Update the filter rate from a `CutoffFrequency` or `SmoothingTime`,
/// preserving state.
pub fn[R : OnePoleRate] OnePoleLowPass::set_rate(
  self : OnePoleLowPass,
  rate : R,
) -> Unit {
  self.share = rate.one_pole_share()
}

///|
/// Clear the filter state without changing the step share.
pub fn OnePoleLowPass::reset(self : OnePoleLowPass) -> Unit {
  self.smoothed = 0.0
}

///|
/// Copy the filter state while retaining the destination step share.
pub fn OnePoleLowPass::copy_state_from(
  self : OnePoleLowPass,
  source : OnePoleLowPass,
) -> Unit {
  self.smoothed = source.smoothed
}

///|
/// Filter one input sample. Resets state and returns `0.0` on non-finite
/// input/output.
pub fn OnePoleLowPass::tick(self : OnePoleLowPass, sample : Float) -> Float {
  guard sample.is_finite() else {
    self.reset()
    return 0.0
  }
  let smoothed = self.smoothed + self.share * (sample - self.smoothed)
  guard smoothed.is_finite() else {
    self.reset()
    return 0.0
  }
  self.smoothed = flush_denormal(smoothed)
  self.smoothed
}

///|
/// Filter one block of samples in place.
pub fn OnePoleLowPass::process_in_place(
  self : OnePoleLowPass,
  buffer : MutArrayView[Float],
) -> Unit {
  for index in 0..<buffer.length() {
    buffer[index] = self.tick(buffer[index])
  }
}

///|
/// Lightweight allocation-free `Float` 1-pole high-pass filter.
pub struct OnePoleHighPass {
  priv mut share : Float
  priv mut smoothed : Float
}

///|
/// Create a 1-pole high-pass filter from a `CutoffFrequency` or `SmoothingTime`.
pub fn[R : OnePoleRate] OnePoleHighPass::OnePoleHighPass(
  rate : R,
) -> OnePoleHighPass {
  { share: rate.one_pole_share(), smoothed: 0.0, }
}

///|
/// Update the filter rate from a `CutoffFrequency` or `SmoothingTime`,
/// preserving state.
pub fn[R : OnePoleRate] OnePoleHighPass::set_rate(
  self : OnePoleHighPass,
  rate : R,
) -> Unit {
  self.share = rate.one_pole_share()
}

///|
/// Clear the filter state without changing the step share.
pub fn OnePoleHighPass::reset(self : OnePoleHighPass) -> Unit {
  self.smoothed = 0.0
}

///|
/// Copy the filter state while retaining the destination step share.
pub fn OnePoleHighPass::copy_state_from(
  self : OnePoleHighPass,
  source : OnePoleHighPass,
) -> Unit {
  self.smoothed = source.smoothed
}

///|
/// Filter one input sample. Resets state and returns `0.0` on non-finite
/// input/output.
pub fn OnePoleHighPass::tick(self : OnePoleHighPass, sample : Float) -> Float {
  guard sample.is_finite() else {
    self.reset()
    return 0.0
  }
  let smoothed = self.smoothed + self.share * (sample - self.smoothed)
  let output = sample - smoothed
  guard smoothed.is_finite() && output.is_finite() else {
    self.reset()
    return 0.0
  }
  self.smoothed = flush_denormal(smoothed)
  output
}

///|
/// Filter one block of samples in place.
pub fn OnePoleHighPass::process_in_place(
  self : OnePoleHighPass,
  buffer : MutArrayView[Float],
) -> Unit {
  for index in 0..<buffer.length() {
    buffer[index] = self.tick(buffer[index])
  }
}
