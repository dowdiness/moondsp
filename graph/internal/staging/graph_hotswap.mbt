///|
priv enum GraphSwapState {
  Playing(@runtime.CompiledGraph)
  Switching(PreparedGraphSwap)
}

///|
priv struct CrossfadeProgress {
  length : Int32
  mut position : Int32
}

///|
priv enum GraphSwapMode {
  Cut
  Crossfade(CrossfadeProgress)
}

///|
priv struct PreparedGraphSwap {
  old : @runtime.CompiledGraph
  next : @runtime.CompiledGraph
  mode : GraphSwapMode
  completion : GraphSwapState
}

///|
/// Block-boundary graph hot swap: swaps between compiled graphs of one
/// channel count with an optional equal-power crossfade. It does not migrate
/// internal node state between graphs.
struct DspHotSwap {
  mut state : GraphSwapState
  crossfade_samples : Int32
  channels : Channels
  /// The output's first and last channel, one buffer for a mono output.
  left : AudioBuffer
  right : AudioBuffer
  /// Each crossfade sample's gain for each side.
  old_gains : FixedArray[Float]
  new_gains : FixedArray[Float]
  mut last_sanitized_count : Int32
}

///|
/// Create a hot-swap wrapper around an active compiled graph, or raise on a
/// negative `crossfade_samples`.
pub fn DspHotSwap::from_graph(
  active : @runtime.CompiledGraph,
  crossfade_samples~ : Int32 = 0,
) -> DspHotSwap raise HotSwapError {
  guard crossfade_samples >= 0 else {
    raise NegativeCrossfade(crossfade_samples)
  }
  let channels = active.channels()
  let capacity = active.compiled_buffer_capacity()
  let left = AudioBuffer::filled(capacity)
  {
    state: Playing(active),
    crossfade_samples,
    channels,
    left,
    right: if channels is Stereo {
      AudioBuffer::filled(capacity)
    } else {
      left
    },
    old_gains: FixedArray::make(capacity, 0.0),
    new_gains: FixedArray::make(capacity, 0.0),
    last_sanitized_count: 0,
  }
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// process() call, by the graphs it rendered and by the crossfade mixing
/// them. Returns 0 if output was clean.
pub fn DspHotSwap::last_sanitized_count(self : DspHotSwap) -> Int32 {
  self.last_sanitized_count
}

///|
/// The output's channel 0 as the last block rendered it.
pub fn DspHotSwap::left(self : DspHotSwap) -> AudioBuffer {
  self.left
}

///|
/// The output's channel 1 as the last block rendered it; for a mono output,
/// the buffer `left` gives.
pub fn DspHotSwap::right(self : DspHotSwap) -> AudioBuffer {
  self.right
}

///|
/// Queue a replacement graph for the next `process(...)` call. A queue
/// during a fade replaces the next graph while retaining the currently
/// playing graph as the old side.
///
/// Raises when the replacement graph's compile-time sample rate, block
/// capacity or channel count differs from the active graph's.
pub fn DspHotSwap::queue_swap(
  self : DspHotSwap,
  next : @runtime.CompiledGraph,
) -> Unit raise HotSwapQueueError {
  let old = match self.state {
    Playing(active) => active
    Switching(prepared) => prepared.old
  }
  if old.compile_sample_rate() != next.compile_sample_rate() {
    raise SampleRateMismatch(
      old.compile_sample_rate(),
      next.compile_sample_rate(),
    )
  }
  let old_capacity = old.compiled_buffer_capacity()
  let next_capacity = next.compiled_buffer_capacity()
  if old_capacity != next_capacity {
    raise BlockCapacityMismatch(old_capacity, next_capacity)
  }
  if old.channels() != next.channels() {
    raise ChannelMismatch(old.channels(), next.channels())
  }
  let mode = if self.crossfade_samples > 0 {
    GraphSwapMode::Crossfade({ length: self.crossfade_samples, position: 0, })
  } else {
    GraphSwapMode::Cut
  }
  self.state = Switching({ old, next, mode, completion: Playing(next), })
}

///|
/// Whether a queued graph is still taking over.
pub fn DspHotSwap::is_switching(self : DspHotSwap) -> Bool {
  self.state is Switching(_)
}

///|
/// Process one full block of the compiled buffer capacity into `left` and
/// `right`, crossfading between the active and pending graphs when a swap is
/// in flight. Allocates nothing.
pub fn DspHotSwap::process(self : DspHotSwap) -> Unit {
  ignore(self.process_frames(self.left.length()))
}

///|
/// Process `frames` samples into `left` and `right`, returning `true` when
/// `0 < frames <= capacity`, or `false` (clearing output to silence) when
/// `frames` is out of range. Allocates nothing.
pub fn DspHotSwap::process_frames(self : DspHotSwap, frames : Int32) -> Bool {
  if frames <= 0 || frames > self.left.length() {
    self.left.fill(0.0)
    if self.channels is Stereo {
      self.right.fill(0.0)
    }
    self.last_sanitized_count = 0
    return false
  }
  match self.state {
    Playing(graph) => self.play(graph, frames~)
    Switching(prepared) =>
      match prepared.mode {
        Cut => {
          self.state = prepared.completion
          self.play(prepared.next, frames~)
        }
        Crossfade(fade) => {
          ignore(prepared.old.process_frames(frames))
          ignore(prepared.next.process_frames(frames))
          self.last_sanitized_count = prepared.old.last_sanitized_count() +
            prepared.next.last_sanitized_count() +
            self.crossfade_block(fade, prepared.old, prepared.next, frames)
          if fade.position >= fade.length {
            self.state = prepared.completion
          }
        }
      }
  }
  true
}

///|
/// Render `graph` and copy its output.
fn DspHotSwap::play(
  self : DspHotSwap,
  graph : @runtime.CompiledGraph,
  frames~ : Int32,
) -> Unit {
  ignore(graph.process_frames(frames))
  self.last_sanitized_count = graph.last_sanitized_count()
  copy_lane(graph.left(), self.left)
  if self.channels is Stereo {
    copy_lane(graph.right(), self.right)
  }
}

///|
/// Mix the outputs of both sides over `[0, n)` with equal-power gains that
/// advance `fade` once per sample, then replace non-finite samples and zero
/// each tail. Precondition: `0 < n <= self.left.length()`.
fn DspHotSwap::crossfade_block(
  self : DspHotSwap,
  fade : CrossfadeProgress,
  old : @runtime.CompiledGraph,
  next : @runtime.CompiledGraph,
  n : Int32,
) -> Int32 {
  for index in 0..<n {
    let progress = hot_swap_progress(fade.position, fade.length)
    self.old_gains[index] = Float::from_double(equal_power_old_gain(progress))
    self.new_gains[index] = Float::from_double(equal_power_new_gain(progress))
    fade.position += 1
  }
  let sanitized = self.crossfade_channel(old.left(), next.left(), self.left, n)
  if self.channels is Stereo {
    sanitized + self.crossfade_channel(old.right(), next.right(), self.right, n)
  } else {
    sanitized
  }
}

///|
/// Mix `old` and `new` into `output` over `[0, n)`, replace its non-finite
/// samples and zero its tail; the count replaced.
fn DspHotSwap::crossfade_channel(
  self : DspHotSwap,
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
fn copy_lane(source : AudioBuffer, target : AudioBuffer) -> Unit {
  for index in 0..<target.length() {
    target.set(index, source.get(index))
  }
}

///|
fn hot_swap_progress(position : Int32, crossfade_samples : Int32) -> Double {
  if crossfade_samples <= 0 {
    1.0
  } else if position <= 0 {
    0.0
  } else if position >= crossfade_samples {
    1.0
  } else {
    position.to_double() / crossfade_samples.to_double()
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
