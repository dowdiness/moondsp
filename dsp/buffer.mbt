///|
/// Thin wrapper around `FixedArray[Float]` for DSP block processing.
pub struct AudioBuffer {
  priv data : FixedArray[Float]
}

///|
/// Wrap a `FixedArray[Float]` by copying its contents.
///
/// The buffer's underlying storage is distinct from the source array;
/// neither side observes mutations made through the other. Mutating
/// the source has no effect on the buffer, and writes through the
/// buffer (via `set` / `fill`) do not propagate back to the source.
/// Use this when ingesting external data of unclear lifetime. For
/// explicit zero-copy adoption, see `AudioBuffer::adopt`.
pub fn AudioBuffer::AudioBuffer(data : FixedArray[Float]) -> AudioBuffer {
  AudioBuffer::adopt(data.copy())
}

///|
/// Wrap a `FixedArray[Float]` without copying.
///
/// The buffer and the source array share storage in both directions:
/// writes through the buffer (`set` / `fill`) mutate the source, and
/// mutations through the source handle appear through the buffer.
/// Use this only for FFI-bridged buffers (e.g., `TypedArray` or
/// `SharedArrayBuffer` wrappers) where the copy cost is genuinely
/// prohibitive and the caller can reason about the source lifetime.
/// Otherwise use `AudioBuffer`.
pub fn AudioBuffer::adopt(data : FixedArray[Float]) -> AudioBuffer {
  { data, }
}

///|
/// Construct an audio buffer pre-filled with `init` (default 0.0).
///
/// The buffer's storage is freshly allocated and not shared with any
/// caller-visible array. Routed through `adopt` to avoid the
/// unnecessary copy `AudioBuffer` would perform on the
/// freshly-allocated `FixedArray`.
pub fn AudioBuffer::filled(size : Int32, init~ : Float = 0.0) -> AudioBuffer {
  AudioBuffer::adopt(FixedArray::make(size, init))
}

///|
/// Get the number of samples stored in the buffer.
pub fn AudioBuffer::length(self : AudioBuffer) -> Int32 {
  self.data.length()
}

///|
/// Fill the buffer with a single sample value.
pub fn AudioBuffer::fill(self : AudioBuffer, value : Float) -> Unit {
  self.data.fill(value)
}

///|
/// Read one sample from the buffer.
#alias("_[_]")
pub fn AudioBuffer::get(self : AudioBuffer, index : Int32) -> Float {
  self.data[index]
}

///|
/// Write one sample into the buffer.
#alias("_[_]=_")
pub fn AudioBuffer::set(
  self : AudioBuffer,
  index : Int32,
  value : Float,
) -> Unit {
  self.data[index] = value
}

///|
/// Test whether `predicate` holds for every sample in the buffer.
#alias(every)
pub fn AudioBuffer::all(
  self : AudioBuffer,
  predicate : (Float) -> Bool raise?,
) -> Bool raise? {
  self.data.all(predicate)
}

///|
/// Test whether `predicate` holds for at least one sample in the buffer.
#alias(exists)
pub fn AudioBuffer::any(
  self : AudioBuffer,
  predicate : (Float) -> Bool raise?,
) -> Bool raise? {
  self.data.any(predicate)
}

///|
/// A read-only view of an `AudioBuffer`: reads see the buffer's current
/// samples, and nothing can write through the view.
#valtype
pub struct BufferView {
  priv buffer : AudioBuffer
}

///|
/// A read-only view of this buffer.
pub fn AudioBuffer::view(self : AudioBuffer) -> BufferView {
  { buffer: self, }
}

///|
/// Get the number of samples the viewed buffer stores.
pub fn BufferView::length(self : BufferView) -> Int32 {
  self.buffer.length()
}

///|
/// Read one sample from the viewed buffer.
#alias("_[_]")
pub fn BufferView::get(self : BufferView, index : Int32) -> Float {
  self.buffer.get(index)
}

///|
/// Test whether `predicate` holds for every sample in the viewed buffer.
pub fn BufferView::all(
  self : BufferView,
  predicate : (Float) -> Bool raise?,
) -> Bool raise? {
  self.buffer.all(predicate)
}

///|
/// Test whether `predicate` holds for at least one sample in the viewed
/// buffer.
pub fn BufferView::any(
  self : BufferView,
  predicate : (Float) -> Bool raise?,
) -> Bool raise? {
  self.buffer.any(predicate)
}

///|
/// A pre-allocated stereo pair of equal-length audio buffers (`left` and `right`).
pub struct StereoBuffer {
  priv left : AudioBuffer
  priv right : AudioBuffer
}

///|
/// Pair two existing channel buffers into a stereo buffer without copying.
/// Raises `ChannelLengthMismatch` if `left` and `right` have different lengths.
pub fn StereoBuffer::StereoBuffer(
  left~ : AudioBuffer,
  right~ : AudioBuffer,
) -> StereoBuffer raise DspValueError {
  guard left.length() == right.length() else {
    raise ChannelLengthMismatch(left.length(), right.length())
  }
  { left, right, }
}

///|
/// Allocate a new stereo buffer with both channels filled with `init` (default 0.0).
pub fn StereoBuffer::filled(size : Int32, init~ : Float = 0.0) -> StereoBuffer {
  {
    left: AudioBuffer::filled(size, init~),
    right: AudioBuffer::filled(size, init~),
  }
}

///|
/// Return the left channel buffer.
pub fn StereoBuffer::left(self : StereoBuffer) -> AudioBuffer {
  self.left
}

///|
/// Return the right channel buffer.
pub fn StereoBuffer::right(self : StereoBuffer) -> AudioBuffer {
  self.right
}

///|
/// Return the number of sample frames stored in each channel.
pub fn StereoBuffer::length(self : StereoBuffer) -> Int32 {
  self.left.length()
}

///|
/// Fill both stereo channels with a single sample value.
pub fn StereoBuffer::fill(self : StereoBuffer, value : Float) -> Unit {
  self.left.fill(value)
  self.right.fill(value)
}
