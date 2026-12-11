///|
/// Render one full block of the compiled buffer capacity into `left` and
/// `right`. Allocates nothing.
pub fn[K] AudioPatch::process(self : AudioPatch[K]) -> Unit {
  self.raw.process()
}

///|
/// Render `frames` samples into `left` and `right` (followed by zeros up to
/// the compiled capacity), returning `true` when `0 < frames <= capacity`, or
/// `false` (clearing output to silence) when `frames` is out of range.
/// Allocates nothing.
pub fn[K] AudioPatch::process_frames(
  self : AudioPatch[K],
  frames : Int32,
) -> Bool {
  self.raw.process_frames(frames)
}

///|
/// The output's channel 0 as the last `process` rendered it. Read it after
/// each `process`; the next one overwrites it.
pub fn[K] AudioPatch::left(self : AudioPatch[K]) -> ArrayView[Float] {
  self.raw.left().as_view()
}

///|
/// The output's channel 1 as the last `process` rendered it; for a mono
/// output, the buffer `left` gives. Read it after each `process`; the next
/// one overwrites it.
pub fn[K] AudioPatch::right(self : AudioPatch[K]) -> ArrayView[Float] {
  self.raw.right().as_view()
}
