///|
/// Checked topology and immutable initial parameters. Runtime state is never
/// retained here: each instantiation owns its nodes, buffers and DSP histories.
priv struct GraphProgram {
  sample_rate : @dsp.SampleRate
  block_size : Int32
  samples : @dsp.SampleStore
  nodes : FixedArray[@model.DspNode[Int32]]
  /// Each node's inferred channel count.
  channels : FixedArray[Channels]
  /// Each node's statically inferred signal rate.
  rates : FixedArray[SignalRate]
  /// Each optimized node's compiled position.
  compiled_of : FixedArray[Int32]
  feedback_edges : FixedArray[(Int32, Int32, InputSlot)]
  /// The source of each feedback edge, ascending, once each.
  taps : FixedArray[Int32]
  /// Whether each node is an `Ago` that hears itself.
  closes : FixedArray[Bool]
  /// For each parameter that glides to a new value, how large a step can be for that.
  glides : FixedArray[Double?]
  /// Whether the times of all loops are known before the loops are computed.
  times_are_known : Bool
  /// Whether each node is an `Ago` in a loop that could get louder and louder.
  can_grow : FixedArray[Bool]
  /// The first lane of each node, then of each tap, then the lane count:
  /// node `k`'s channel `c` is lane `lane_of[k] + c`.
  lane_of : FixedArray[Int32]
}

///|
/// The first lane of each node, one lane per channel, then of each tap,
/// which has its source's channels, then the lane count.
fn lane_offsets(
  channels : FixedArray[Channels],
  taps : FixedArray[Int32],
) -> FixedArray[Int32] {
  let count = channels.length()
  let lane_of = FixedArray::make(count + taps.length() + 1, 0)
  for k in 0..<count {
    lane_of[k + 1] = lane_of[k] + channels[k].width()
  }
  for t in 0..<taps.length() {
    lane_of[count + t + 1] = lane_of[count + t] + channels[taps[t]].width()
  }
  lane_of
}
