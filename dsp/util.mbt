///|
/// Check whether a floating-point value is finite (not NaN, not Inf).
pub fn is_finite(value : Double) -> Bool {
  !value.is_nan() && !value.is_inf()
}

///|
/// Check whether a floating-point value is finite and strictly positive.
pub fn is_finite_positive(value : Double) -> Bool {
  !value.is_nan() && !value.is_inf() && value > 0.0
}

///|
/// Replace non-finite samples (NaN, Inf) with 0.0 in-place.
/// Returns the number of samples replaced. This is the output firewall —
/// the last line of defense before samples leave the DSP engine.
pub fn sanitize_buffer(buffer : MutArrayView[Float]) -> Int32 {
  let mut sanitized = 0
  for i in 0..<buffer.length() {
    if !buffer[i].is_finite() {
      buffer[i] = 0.0
      sanitized = sanitized + 1
    }
  }
  sanitized
}
