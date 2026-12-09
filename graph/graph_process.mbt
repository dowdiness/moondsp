///|
/// Process one block of the context's block size into the buffers `left`
/// and `right` give. Allocates nothing.
pub fn[K] AudioPatch::process(
  self : AudioPatch[K],
  context : DspContext,
) -> Unit {
  self.raw.process(context)
}

///|
/// The output's channel 0 as the last `process` rendered it. Read it after
/// each `process`; the next one overwrites it.
pub fn[K] AudioPatch::left(self : AudioPatch[K]) -> BufferView {
  self.raw.left().view()
}

///|
/// The output's channel 1 as the last `process` rendered it; for a mono
/// output, the buffer `left` gives. Read it after each `process`; the next
/// one overwrites it.
pub fn[K] AudioPatch::right(self : AudioPatch[K]) -> BufferView {
  self.raw.right().view()
}
