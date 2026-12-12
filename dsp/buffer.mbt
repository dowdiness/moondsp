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
pub fn AudioBuffer::all(
  self : AudioBuffer,
  predicate : (Float) -> Bool raise?,
) -> Bool raise? {
  self.data.all(predicate)
}

///|
/// Test whether `predicate` holds for at least one sample in the buffer.
pub fn AudioBuffer::any(
  self : AudioBuffer,
  predicate : (Float) -> Bool raise?,
) -> Bool raise? {
  self.data.any(predicate)
}

///|
/// Return a mutable slice view of this buffer over `[start, end)`.
pub fn AudioBuffer::mut_view(
  self : AudioBuffer,
  start~ : Int32 = 0,
  end? : Int32,
) -> MutArrayView[Float] {
  match end {
    Some(e) => self.data.mut_view(start~, end=e)
    None => self.data.mut_view(start~)
  }
}

///|
/// Return a read-only slice view of this buffer over `[start, end)`.
pub fn AudioBuffer::as_view(
  self : AudioBuffer,
  start~ : Int32 = 0,
  end? : Int32,
) -> ArrayView[Float] {
  match end {
    Some(e) => self.data[start:e]
    None => self.data[start:]
  }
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

///|
/// A non-owning read-only stereo view pairing equal-length left and right slices.
#valtype
pub struct StereoView {
  priv left : ArrayView[Float]
  priv right : ArrayView[Float]
}

///|
/// Pair two read-only channel slices into a stereo view.
/// Raises `ChannelLengthMismatch` if `left` and `right` have different lengths.
pub fn StereoView::StereoView(
  left~ : ArrayView[Float],
  right~ : ArrayView[Float],
) -> StereoView raise DspValueError {
  guard left.length() == right.length() else {
    raise ChannelLengthMismatch(left.length(), right.length())
  }
  { left, right, }
}

///|
/// Return the read-only left channel slice.
pub fn StereoView::left(self : StereoView) -> ArrayView[Float] {
  self.left
}

///|
/// Return the read-only right channel slice.
pub fn StereoView::right(self : StereoView) -> ArrayView[Float] {
  self.right
}

///|
/// Return the number of sample frames in this stereo view.
pub fn StereoView::length(self : StereoView) -> Int32 {
  self.left.length()
}

///|
/// Return a read-only sub-view over `[start, end)`.
pub fn StereoView::as_view(
  self : StereoView,
  start~ : Int32 = 0,
  end? : Int32,
) -> StereoView {
  match end {
    Some(e) => { left: self.left[start:e], right: self.right[start:e], }
    None => { left: self.left[start:], right: self.right[start:], }
  }
}

///|
/// Return a read-only stereo view of this buffer over `[start, end)`.
pub fn StereoBuffer::as_view(
  self : StereoBuffer,
  start~ : Int32 = 0,
  end? : Int32,
) -> StereoView {
  {
    left: self.left.as_view(start~, end?),
    right: self.right.as_view(start~, end?),
  }
}

///|
/// A non-owning mutable stereo view pairing equal-length left and right slices.
#valtype
pub struct MutStereoView {
  priv left : MutArrayView[Float]
  priv right : MutArrayView[Float]
}

///|
/// Pair two mutable channel slices into a mutable stereo view.
/// Raises `ChannelLengthMismatch` if `left` and `right` have different lengths.
pub fn MutStereoView::MutStereoView(
  left~ : MutArrayView[Float],
  right~ : MutArrayView[Float],
) -> MutStereoView raise DspValueError {
  guard left.length() == right.length() else {
    raise ChannelLengthMismatch(left.length(), right.length())
  }
  { left, right, }
}

///|
/// Return the mutable left channel slice.
pub fn MutStereoView::left(self : MutStereoView) -> MutArrayView[Float] {
  self.left
}

///|
/// Return the mutable right channel slice.
pub fn MutStereoView::right(self : MutStereoView) -> MutArrayView[Float] {
  self.right
}

///|
/// Return the number of sample frames in this mutable stereo view.
pub fn MutStereoView::length(self : MutStereoView) -> Int32 {
  self.left.length()
}

///|
/// Fill both channels of this mutable stereo view with `value`.
pub fn MutStereoView::fill(self : MutStereoView, value : Float) -> Unit {
  for i in 0..<self.left.length() {
    self.left[i] = value
    self.right[i] = value
  }
}

///|
/// Return a mutable sub-view over `[start, end)`.
pub fn MutStereoView::mut_view(
  self : MutStereoView,
  start~ : Int32 = 0,
  end? : Int32,
) -> MutStereoView {
  match end {
    Some(e) =>
      {
        left: self.left.mut_view(start~, end=e),
        right: self.right.mut_view(start~, end=e),
      }
    None =>
      { left: self.left.mut_view(start~), right: self.right.mut_view(start~), }
  }
}

///|
/// Return a read-only stereo view over `[start, end)`.
pub fn MutStereoView::as_view(
  self : MutStereoView,
  start~ : Int32 = 0,
  end? : Int32,
) -> StereoView {
  match end {
    Some(e) => { left: self.left[start:e], right: self.right[start:e], }
    None => { left: self.left[start:], right: self.right[start:], }
  }
}

///|
/// Return a mutable stereo view of this buffer over `[start, end)`.
pub fn StereoBuffer::mut_view(
  self : StereoBuffer,
  start~ : Int32 = 0,
  end? : Int32,
) -> MutStereoView {
  {
    left: self.left.mut_view(start~, end?),
    right: self.right.mut_view(start~, end?),
  }
}

///|
let empty_float_array : FixedArray[Float] = []

///|
/// Return an empty zero-length read-only stereo view. Allocates nothing.
pub fn StereoView::empty() -> StereoView {
  { left: empty_float_array[:], right: empty_float_array[:], }
}

///|
/// Return an empty zero-length mutable stereo view. Allocates nothing.
pub fn MutStereoView::empty() -> MutStereoView {
  { left: empty_float_array.mut_view(), right: empty_float_array.mut_view(), }
}
