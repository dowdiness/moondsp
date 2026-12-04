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
  /// One buffer per channel for each side of a crossfade.
  old_outputs : FixedArray[AudioBuffer]
  new_outputs : FixedArray[AudioBuffer]
  /// Each crossfade sample's gain for each side.
  old_gains : FixedArray[Double]
  new_gains : FixedArray[Double]
}

///|
/// Failure reason for result-typed hot-swap queue APIs.
#derive(Debug)
pub(all) enum HotSwapQueueError {
  SampleRateMismatch(Double, Double)
  BlockCapacityMismatch(Int32, Int32)
  ChannelMismatch(Channels, Channels)
}

///|
pub extend HotSwapQueueError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for HotSwapQueueError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend HotSwapQueueError with Show::{to_string, output}

///|
/// Create a hot-swap wrapper around an active compiled graph.
pub fn DspHotSwap::from_graph(
  active : @runtime.CompiledGraph,
  crossfade_samples~ : Int32 = 0,
) -> DspHotSwap {
  let channels = active.channels()
  let capacity = active.compiled_buffer_capacity()
  {
    state: Playing(active),
    crossfade_samples: clamp_crossfade_samples(crossfade_samples),
    channels,
    old_outputs: FixedArray::makei(channels.width(), _ => {
      AudioBuffer::filled(capacity)
    }),
    new_outputs: FixedArray::makei(channels.width(), _ => {
      AudioBuffer::filled(capacity)
    }),
    old_gains: FixedArray::make(capacity, 0.0),
    new_gains: FixedArray::make(capacity, 0.0),
  }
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
/// Process one block into `outputs`, one buffer per channel, crossfading
/// between the active and pending graphs when a swap is in flight.
pub fn DspHotSwap::process(
  self : DspHotSwap,
  context : DspContext,
  outputs : FixedArray[AudioBuffer],
) -> Unit {
  match self.state {
    Playing(graph) => graph.process(context, outputs)
    Switching(prepared) =>
      match prepared.mode {
        Cut => {
          self.state = prepared.completion
          prepared.next.process(context, outputs)
        }
        Crossfade(fade) => {
          guard outputs.length() == self.channels.width() else {
            abort("one output buffer per output channel")
          }
          prepared.old.process(context, self.old_outputs)
          prepared.next.process(context, self.new_outputs)
          self.crossfade_block(
            fade,
            outputs,
            self.sample_count(context, outputs),
          )
          if fade.position >= fade.length {
            self.state = prepared.completion
          }
        }
      }
  }
}

///|
/// The samples a crossfade block mixes: up to the block size and the
/// shortest output buffer, within the scratch capacity.
fn DspHotSwap::sample_count(
  self : DspHotSwap,
  context : DspContext,
  outputs : FixedArray[AudioBuffer],
) -> Int32 {
  let n = context
    .block_size()
    .min(outputs[0].length())
    .min(self.old_gains.length())
  if self.channels is Stereo {
    n.min(outputs[1].length())
  } else {
    n
  }
}

///|
/// Mix the scratch buffers of both sides into `outputs` over `[0, n)` with
/// equal-power gains that advance `fade` once per sample, then replace
/// non-finite samples and zero each tail.
fn DspHotSwap::crossfade_block(
  self : DspHotSwap,
  fade : CrossfadeProgress,
  outputs : FixedArray[AudioBuffer],
  n : Int32,
) -> Unit {
  if n <= 0 {
    outputs[0].fill(0.0)
    if self.channels is Stereo {
      outputs[1].fill(0.0)
    }
    return
  }
  for index in 0..<n {
    let progress = hot_swap_progress(fade.position, fade.length)
    self.old_gains[index] = equal_power_old_gain(progress)
    self.new_gains[index] = equal_power_new_gain(progress)
    fade.position += 1
  }
  self.crossfade_channel(0, outputs[0], n)
  if self.channels is Stereo {
    self.crossfade_channel(1, outputs[1], n)
  }
}

///|
/// Mix channel `c` of both sides into `output` over `[0, n)`, replace its
/// non-finite samples and zero its tail.
fn DspHotSwap::crossfade_channel(
  self : DspHotSwap,
  c : Int32,
  output : AudioBuffer,
  n : Int32,
) -> Unit {
  let old = self.old_outputs[c]
  let new = self.new_outputs[c]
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
