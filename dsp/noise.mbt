///|
/// Deterministic white-noise source with explicit RNG state.
pub struct Noise {
  priv mut state : UInt32
}

///|
/// Create a new white-noise generator from an explicit seed.
pub fn Noise::Noise(seed : UInt32) -> Noise {
  { state: normalize_seed(seed), }
}

///|
/// Expose the current RNG state for testing and diagnostics.
pub fn Noise::seed(self : Noise) -> UInt32 {
  self.state
}

///|
/// Copy only the RNG state from another noise generator.
///
/// The destination generator remains its own runtime object.
pub fn Noise::copy_state_from(self : Noise, source : Noise) -> Unit {
  self.state = source.state
}

///|
/// Reset the generator to a new explicit seed.
pub fn Noise::reset(self : Noise, seed : UInt32) -> Unit {
  self.state = normalize_seed(seed)
}

///|
/// Generate one white-noise sample in the range `[-1.0, 1.0]`.
pub fn Noise::tick(self : Noise) -> Float {
  self.state = next_state(self.state)
  // Bias to signed full scale before rounding, so small amplitudes survive.
  Float::from_int((self.state ^ 0x80000000U).reinterpret_as_int()) /
  2147483648.0
}

///|
/// Fill an output buffer with white-noise samples.
pub fn Noise::process(
  self : Noise,
  context : DspContext,
  output : AudioBuffer,
) -> Unit {
  let sample_count = effective_sample_count(context, output)

  if sample_count <= 0 {
    output.fill(0.0)
    return
  }

  for index = 0; index < sample_count; index = index + 1 {
    output.set(index, self.tick())
  }

  for index = sample_count; index < output.length(); index = index + 1 {
    output.set(index, 0.0)
  }
}

///|
fn normalize_seed(seed : UInt32) -> UInt32 {
  if seed == 0U {
    0x6D2B79F5U
  } else {
    seed
  }
}

///|
fn next_state(state : UInt32) -> UInt32 {
  normalize_seed(state * 1664525U + 1013904223U)
}
