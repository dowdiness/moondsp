///|
/// Stateless in-place gain processor for Phase 1 block processing.
pub struct Gain {}

///|
/// Create a gain processor.
pub fn Gain::Gain() -> Gain {
  Gain::{ }
}

///|
/// Apply a scalar gain to a block of audio samples in place.
pub fn Gain::process(
  self : Gain,
  context~ : DspContext,
  buffer~ : AudioBuffer,
  amount~ : Double,
) -> Unit {
  ignore(self)
  let sample_count = effective_sample_count(context, buffer)
  if sample_count <= 0 || !is_finite(amount) {
    buffer.fill(0.0)
    return
  }

  for index = 0; index < sample_count; index = index + 1 {
    buffer.set(index, buffer.get(index) * amount)
  }

  for index = sample_count; index < buffer.length(); index = index + 1 {
    buffer.set(index, 0.0)
  }
}

///|
/// `input` scaled by an envelope value, then by `amount`.
pub fn envelope_gain_sample(
  input : Double,
  envelope : Double,
  amount : Double,
) -> Double {
  input * envelope * amount
}
