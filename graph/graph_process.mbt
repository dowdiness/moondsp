///|
/// Run the compiled graph for one block into `outputs`, one buffer per
/// output channel: the samples up to the block size or the shortest buffer,
/// then zeros. Aborts unless `outputs` has `channels()` buffers. Allocates
/// nothing.
pub fn[K] Dsp::process(
  self : Dsp[K],
  context : DspContext,
  outputs : FixedArray[AudioBuffer],
) -> Unit {
  self.raw.process(context, outputs)
}
