///|
/// Stateless in-place mixer for combining audio buffers.
pub struct Mix {}

///|
/// Create a mix processor.
pub fn Mix::Mix() -> Mix {
  Mix::{ }
}

///|
/// Add one input buffer into the output buffer without implicit clipping.
pub fn Mix::process(
  self : Mix,
  context : DspContext,
  output : AudioBuffer,
  input : AudioBuffer,
) -> Unit {
  ignore(self)
  let sample_count = mix_sample_count(context, output, input)
  if sample_count <= 0 {
    output.fill(0.0)
    return
  }

  for index = 0; index < sample_count; index = index + 1 {
    output.set(index, output.get(index) + input.get(index))
  }

  for index = sample_count; index < output.length(); index = index + 1 {
    output.set(index, 0.0)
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
