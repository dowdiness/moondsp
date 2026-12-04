///|
/// Run the compiled graph for one block of the context's block size into
/// the buffers `left` and `right` give: those samples, then zeros. A block
/// of no samples or more than the compiled block size renders silence.
/// Allocates nothing.
pub fn[K] Dsp::process(self : Dsp[K], context : DspContext) -> Unit {
  self.raw.process(context)
}

///|
/// The output's channel 0 as the last `process` rendered it. Read it after
/// each `process`; the next one overwrites it.
pub fn[K] Dsp::left(self : Dsp[K]) -> BufferView {
  self.raw.left().view()
}

///|
/// The output's channel 1 as the last `process` rendered it; for a mono
/// output, the buffer `left` gives. Read it after each `process`; the next
/// one overwrites it.
pub fn[K] Dsp::right(self : Dsp[K]) -> BufferView {
  self.raw.right().view()
}
