///|
/// Add samples from `src` into `self` in place without implicit clipping.
/// Samples beyond the effective block length are zeroed.
pub fn AudioBuffer::mix_from(
  self : AudioBuffer,
  context : DspContext,
  src : AudioBuffer,
) -> Unit {
  let sample_count = mix_sample_count(context, self, src)
  if sample_count <= 0 {
    self.fill(0.0)
    return
  }

  for index = 0; index < sample_count; index = index + 1 {
    self.set(index, self.get(index) + src.get(index))
  }

  for index = sample_count; index < self.length(); index = index + 1 {
    self.set(index, 0.0)
  }
}

///|
fn mix_sample_count(
  context : DspContext,
  output : AudioBuffer,
  input : AudioBuffer,
) -> Int32 {
  let block_size = context.block_size()
  let output_len = output.length()
  let input_len = input.length()
  let bounded_len = if output_len < input_len { output_len } else { input_len }
  if bounded_len < block_size {
    bounded_len
  } else {
    block_size
  }
}

///|
/// The mono sample of a stereo pair: the mean of its channels.
pub fn mixdown_sample(left : Float, right : Float) -> Float {
  Float::from_double((left.to_double() + right.to_double()) * 0.5)
}
