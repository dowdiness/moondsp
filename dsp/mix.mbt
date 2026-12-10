///|
/// Add samples from `src` into `self` in place without implicit clipping.
/// Samples beyond `src.length()` are zeroed.
pub fn AudioBuffer::mix_from(
  self : AudioBuffer,
  src : ArrayView[Float],
) -> Unit {
  let output_len = self.length()
  let input_len = src.length()
  let sample_count = if output_len < input_len { output_len } else { input_len }
  for index in 0..<sample_count {
    self.set(index, self.get(index) + src[index])
  }
  for index in sample_count..<output_len {
    self.set(index, 0.0)
  }
}

///|
/// The mono sample of a stereo pair: the mean of its channels.
pub fn mixdown_sample(left : Float, right : Float) -> Float {
  Float::from_double((left.to_double() + right.to_double()) * 0.5)
}
