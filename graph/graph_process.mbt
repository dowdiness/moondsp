///|
/// Run the compiled graph for one buffer and write the final output into
/// `output`.
pub fn[K] Dsp::process(
  self : Dsp[K],
  context : DspContext,
  output : AudioBuffer,
) -> Unit {
  self.outputs[0] = output
  self.raw.process(context, self.outputs)
}

///|
/// Run the compiled stereo graph for one buffer and write the final output into
/// explicit left and right buffers.
pub fn[K] StereoDsp::process(
  self : StereoDsp[K],
  context : DspContext,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
) -> Unit {
  self.outputs[0] = left_output
  self.outputs[1] = right_output
  self.raw.process(context, self.outputs)
}
