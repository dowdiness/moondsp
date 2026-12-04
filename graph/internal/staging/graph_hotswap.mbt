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
  old_gains : FixedArray[Double]
  new_gains : FixedArray[Double]
}

///|
/// Create a hot-swap wrapper around an active compiled graph.
pub fn DspHotSwap::from_graph(
  active : @runtime.CompiledGraph,
  crossfade_samples~ : Int32 = 0,
) -> DspHotSwap {
  let channels = active.channels()
  let capacity = active.compiled_buffer_capacity()
  let left = AudioBuffer::filled(capacity)
  {
    state: Playing(active),
    crossfade_samples: clamp_crossfade_samples(crossfade_samples),
    channels,
    left,
    right: if channels is Stereo {
      AudioBuffer::filled(capacity)
    } else {
      left
    },
    old_gains: FixedArray::make(capacity, 0.0),
    new_gains: FixedArray::make(capacity, 0.0),
  }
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
/// Returns an error when the replacement graph is incompatible with the active
/// graph's compile-time sample rate, block capacity or channel count.
pub fn DspHotSwap::queue_swap(
  self : DspHotSwap,
  next : @runtime.CompiledGraph,
) -> Result[Unit, HotSwapQueueError] {
  let old = match self.state {
    Playing(active) => active
    Switching(prepared) => prepared.old
  }
  if old.compile_sample_rate() != next.compile_sample_rate() {
    return Err(
      SampleRateMismatch(old.compile_sample_rate(), next.compile_sample_rate()),
    )
  }
  let old_capacity = old.compiled_buffer_capacity()
  let next_capacity = next.compiled_buffer_capacity()
  if old_capacity != next_capacity {
    return Err(BlockCapacityMismatch(old_capacity, next_capacity))
  }
  if old.channels() != next.channels() {
    return Err(ChannelMismatch(old.channels(), next.channels()))
  }
  let mode = if self.crossfade_samples > 0 {
    GraphSwapMode::Crossfade({ length: self.crossfade_samples, position: 0, })
  } else {
    GraphSwapMode::Cut
  }
  self.state = Switching({ old, next, mode, completion: Playing(next), })
  Ok(())
}

///|
/// Whether a queued graph is still taking over.
pub fn DspHotSwap::is_switching(self : DspHotSwap) -> Bool {
  self.state is Switching(_)
}

///|
/// Process one block of the context's block size into the buffers `left`
/// and `right` give, crossfading between the active and pending graphs when
/// a swap is in flight.
pub fn DspHotSwap::process(self : DspHotSwap, context : DspContext) -> Unit {
  match self.state {
    Playing(graph) => self.play(graph, context)
    Switching(prepared) =>
      match prepared.mode {
        Cut => {
          self.state = prepared.completion
          self.play(prepared.next, context)
        }
        Crossfade(fade) => {
          prepared.old.process(context)
          prepared.next.process(context)
          self.crossfade_block(
            fade,
            prepared.old,
            prepared.next,
            context.block_size(),
          )
          if fade.position >= fade.length {
            self.state = prepared.completion
          }
        }
      }
  }
}

///|
/// Render `graph` and copy its output.
fn DspHotSwap::play(
  self : DspHotSwap,
  graph : @runtime.CompiledGraph,
  context : DspContext,
) -> Unit {
  graph.process(context)
  copy_lane(graph.left(), self.left)
  if self.channels is Stereo {
    copy_lane(graph.right(), self.right)
  }
}

///|
/// Mix the outputs of both sides over `[0, n)` with equal-power gains that
/// advance `fade` once per sample, then replace non-finite samples and zero
/// each tail; silence for a block of no samples or more than the capacity.
fn DspHotSwap::crossfade_block(
  self : DspHotSwap,
  fade : CrossfadeProgress,
  old : @runtime.CompiledGraph,
  next : @runtime.CompiledGraph,
  n : Int32,
) -> Unit {
  if n <= 0 || n > self.left.length() {
    self.left.fill(0.0)
    if self.channels is Stereo {
      self.right.fill(0.0)
    }
    return
  }
  for index in 0..<n {
    let progress = hot_swap_progress(fade.position, fade.length)
    self.old_gains[index] = equal_power_old_gain(progress)
    self.new_gains[index] = equal_power_new_gain(progress)
    fade.position += 1
  }
  self.crossfade_channel(old.left(), next.left(), self.left, n)
  if self.channels is Stereo {
    self.crossfade_channel(old.right(), next.right(), self.right, n)
  }
}

///|
/// Mix `old` and `new` into `output` over `[0, n)`, replace its non-finite
/// samples and zero its tail.
fn DspHotSwap::crossfade_channel(
  self : DspHotSwap,
  old : AudioBuffer,
  new : AudioBuffer,
  output : AudioBuffer,
  n : Int32,
) -> Unit {
  let old_gains = self.old_gains
  let new_gains = self.new_gains
  for index in 0..<n {
    output.set(
      index,
      old.get(index) * old_gains[index] + new.get(index) * new_gains[index],
    )
  }
  ignore(@dsp.sanitize_buffer(output, n))
  for index in n..<output.length() {
    output.set(index, 0.0)
  }
}

///|
fn copy_lane(source : AudioBuffer, target : AudioBuffer) -> Unit {
  for index in 0..<target.length() {
    target.set(index, source.get(index))
  }
}

///|
fn clamp_crossfade_samples(crossfade_samples : Int32) -> Int32 {
  if crossfade_samples > 0 {
    crossfade_samples
  } else {
    0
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
