///|
/// Equal-power crossfade mixer between two compatible compiled graphs over a
/// positive sample length. Owns only the transient mix buffers and gain tables
/// needed while a crossfade is in flight; `PatchRuntime` owns the swap
/// lifecycle.
struct Crossfader {
  old : @runtime.CompiledGraph
  next : @runtime.CompiledGraph
  channels : Channels
  /// The mixed output's channel 0 and channel 1 (aliased for mono).
  left : AudioBuffer
  right : AudioBuffer
  /// Prebuilt read-only stereo view over `left` and `right` (0-alloc reads).
  output_view : @dsp.StereoView
  /// Per-sample equal-power gains for one block.
  old_gains : FixedArray[Float]
  new_gains : FixedArray[Float]
  length : Int32
  mut position : Int32
  mut has_output : Bool
  mut last_sanitized_count : Int32
}

///|
/// Create an equal-power crossfader between `old` and `next` over `length`
/// samples. Precondition: `length > 0`, and `old` and `next` share the same
/// channel count and compiled buffer capacity (guaranteed by `PatchRuntime`).
pub fn Crossfader::new(
  old : @runtime.CompiledGraph,
  next : @runtime.CompiledGraph,
  length~ : Int32,
) -> Crossfader {
  let channels = old.channels()
  let capacity = old.compiled_buffer_capacity()
  let left = AudioBuffer::filled(capacity)
  let right = if channels is Stereo {
    AudioBuffer::filled(capacity)
  } else {
    left
  }
  let output_view = @dsp.StereoView(left=left.as_view(), right=right.as_view()) catch {
    _ => abort("Crossfader: mix buffers share capacity")
  }
  {
    old,
    next,
    channels,
    left,
    right,
    output_view,
    old_gains: FixedArray::make(capacity, 0.0),
    new_gains: FixedArray::make(capacity, 0.0),
    length,
    position: 0,
    has_output: false,
    last_sanitized_count: 0,
  }
}

///|
/// Whether more crossfade samples remain to be rendered.
pub fn Crossfader::is_active(self : Crossfader) -> Bool {
  self.position < self.length
}

///|
/// Whether at least one block has been rendered into `left` and `right`.
pub fn Crossfader::has_output(self : Crossfader) -> Bool {
  self.has_output
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// `process` call, by both graphs and by the crossfade mix.
pub fn Crossfader::last_sanitized_count(self : Crossfader) -> Int32 {
  self.last_sanitized_count
}

///|
/// Channel 0 of the last crossfaded block.
pub fn Crossfader::left(self : Crossfader) -> AudioBuffer {
  self.left
}

///|
/// Channel 1 of the last crossfaded block (aliased to `left` for mono).
pub fn Crossfader::right(self : Crossfader) -> AudioBuffer {
  self.right
}

///|
/// Read-only stereo view of the last crossfaded block (zero allocations).
pub fn Crossfader::output(self : Crossfader) -> @dsp.StereoView {
  self.output_view
}

///|
/// Render and equal-power mix one full block into `left` and `right`.
/// Allocates nothing.
pub fn Crossfader::process(self : Crossfader) -> Unit {
  ignore(self.process_frames(self.left.length()))
}

///|
/// Render and equal-power mix `frames` samples into `left` and `right`,
/// returning `true` when `0 < frames <= capacity`, or `false` (clearing output
/// to silence) when `frames` is out of range. Allocates nothing.
pub fn Crossfader::process_frames(self : Crossfader, frames : Int32) -> Bool {
  if frames <= 0 || frames > self.left.length() {
    self.left.fill(0.0)
    if self.channels is Stereo {
      self.right.fill(0.0)
    }
    self.last_sanitized_count = 0
    self.has_output = true
    return false
  }
  ignore(self.old.process_frames(frames))
  ignore(self.next.process_frames(frames))
  self.last_sanitized_count = self.old.last_sanitized_count() +
    self.next.last_sanitized_count() +
    self.crossfade_block(frames)
  self.has_output = true
  true
}

///|
/// Mix the outputs of `old` and `next` over `[0, n)` with equal-power gains
/// that advance `position` once per sample, then sanitize and zero each tail.
/// Precondition: `0 < n <= self.left.length()`.
fn Crossfader::crossfade_block(self : Crossfader, n : Int32) -> Int32 {
  for index in 0..<n {
    let progress = crossfade_progress(self.position, self.length)
    self.old_gains[index] = Float::from_double(equal_power_old_gain(progress))
    self.new_gains[index] = Float::from_double(equal_power_new_gain(progress))
    self.position += 1
  }
  let sanitized = self.crossfade_channel(
    self.old.left(),
    self.next.left(),
    self.left,
    n,
  )
  if self.channels is Stereo {
    sanitized +
    self.crossfade_channel(self.old.right(), self.next.right(), self.right, n)
  } else {
    sanitized
  }
}

///|
/// Mix `old` and `new` into `output` over `[0, n)`, replace non-finite samples
/// and zero its tail; returns the count replaced.
fn Crossfader::crossfade_channel(
  self : Crossfader,
  old : AudioBuffer,
  new : AudioBuffer,
  output : AudioBuffer,
  n : Int32,
) -> Int32 {
  let old_gains = self.old_gains
  let new_gains = self.new_gains
  for index in 0..<n {
    output.set(
      index,
      old.get(index) * old_gains[index] + new.get(index) * new_gains[index],
    )
  }
  let sanitized = @dsp.sanitize_buffer(output.mut_view(end=n))
  for index in n..<output.length() {
    output.set(index, 0.0)
  }
  sanitized
}

///|
fn crossfade_progress(position : Int32, length : Int32) -> Double {
  if position <= 0 {
    0.0
  } else if position >= length {
    1.0
  } else {
    position.to_double() / length.to_double()
  }
}

///|
fn equal_power_old_gain(progress : Double) -> Double {
  @trig.cos(progress * 0.5 * @math.PI)
}

///|
fn equal_power_new_gain(progress : Double) -> Double {
  @trig.sin(progress * 0.5 * @math.PI)
}
