///|
/// Block-boundary mono graph hot swap: crossfades from the active graph to a
/// queued one. Controls address the active and any pending graph by the
/// slots of the template of the graph it was made from.
struct DspHotSwap[K] {
  raw : @staging.DspHotSwap
  /// Holds the caller's output buffer for each `process`.
  outputs : FixedArray[AudioBuffer]
  mut active : Dsp[K]
  mut pending : Dsp[K]?
  /// Why the last control it refused was refused.
  rejection : Rejection[K]
}

///|
/// Terminal-stereo counterpart of `DspHotSwap`.
struct StereoDspHotSwap[K] {
  raw : @staging.DspHotSwap
  /// Holds the caller's left and right buffers for each `process`.
  outputs : FixedArray[AudioBuffer]
  mut active : StereoDsp[K]
  mut pending : StereoDsp[K]?
  rejection : Rejection[K]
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
fn hot_swap_queue_error_from_staging(
  error : @staging.HotSwapQueueError,
) -> HotSwapQueueError {
  match error {
    @staging.HotSwapQueueError::SampleRateMismatch(active_rate, next_rate) =>
      HotSwapQueueError::SampleRateMismatch(active_rate, next_rate)
    @staging.HotSwapQueueError::BlockCapacityMismatch(
      active_capacity,
      next_capacity,
    ) =>
      HotSwapQueueError::BlockCapacityMismatch(active_capacity, next_capacity)
    @staging.HotSwapQueueError::ChannelMismatch(active, next) =>
      HotSwapQueueError::ChannelMismatch(
        channels_from_model(active),
        channels_from_model(next),
      )
  }
}

///|
fn hot_swap_queue_result_from_staging(
  result : Result[Unit, @staging.HotSwapQueueError],
) -> Result[Unit, HotSwapQueueError] {
  match result {
    Ok(_) => Ok(())
    Err(error) => Err(hot_swap_queue_error_from_staging(error))
  }
}

///|
/// Create a hot-swap wrapper around an active mono compiled graph.
pub fn[K] DspHotSwap::from_graph(
  active : Dsp[K],
  crossfade_samples~ : Int32 = 0,
) -> DspHotSwap[K] {
  {
    raw: @staging.DspHotSwap::from_graph(active.raw, crossfade_samples~),
    outputs: FixedArray::make(1, AudioBuffer::filled(0)),
    active,
    pending: None,
    rejection: Rejection(active.slots),
  }
}

///|
/// Promote the pending graph once the swap to it has finished.
fn[K] DspHotSwap::settle(self : DspHotSwap[K]) -> Unit {
  if self.pending is Some(next) && !self.raw.is_switching() {
    self.active = next
    self.pending = None
  }
}

///|
/// The graph playing once any swap in flight finishes.
fn[K] DspHotSwap::newest(self : DspHotSwap[K]) -> Dsp[K] {
  self.settle()
  match self.pending {
    Some(next) => next
    None => self.active
  }
}

///|
/// Queue a replacement graph for the next `process(...)` call. Slots keep
/// addressing the keys of the graph the hot swap was made from: one the
/// replacement does not bind reports `UnknownKey`.
///
/// Returns an error when the replacement graph is incompatible with the active
/// graph's compile-time sample rate, block capacity or channel count.
pub fn[K : Eq] DspHotSwap::queue_swap(
  self : DspHotSwap[K],
  next : Dsp[K],
) -> Result[Unit, HotSwapQueueError] {
  self.settle()
  let result = hot_swap_queue_result_from_staging(self.raw.queue_swap(next.raw))
  if result is Ok(_) {
    self.pending = Some(next.rekeyed(self.active.slots.keys))
  }
  result
}

///|
/// Process one block, crossfading between the active and pending graphs when a
/// swap is in flight.
pub fn[K] DspHotSwap::process(
  self : DspHotSwap[K],
  context : DspContext,
  output : AudioBuffer,
) -> Unit {
  self.outputs[0] = output
  self.raw.process(context, self.outputs)
}

///|
/// The slot of `key` in the template of the graph the hot swap was made
/// from, or `None` when it does not bind `key`.
pub fn[K : Eq] DspHotSwap::slot(self : DspHotSwap[K], key : K) -> ControlSlot? {
  self.active.slots.slot(key)
}

///|
/// Set every target of `slot` in the active and any pending graph, or change
/// nothing when either refuses `value`, with the details in
/// `last_rejection`. Allocates nothing.
pub fn[K] DspHotSwap::write(
  self : DspHotSwap[K],
  slot : ControlSlot,
  value : Double,
) -> GraphControlError? {
  self.settle()
  let active = self.active
  let rejection = self.rejection
  if active.slots.check(active.raw, slot, value, rejection) is Some(error) {
    return Some(error)
  }
  if self.pending is Some(next) &&
    next.slots.check(next.raw, slot, value, rejection) is Some(error) {
    return Some(error)
  }
  active.slots.apply(active.raw, active.cells, slot, value)
  if self.pending is Some(next) {
    next.slots.apply(next.raw, next.cells, slot, value)
  }
  None
}

///|
/// Resolve `key` and `write` it.
pub fn[K : Eq] DspHotSwap::set(
  self : DspHotSwap[K],
  key : K,
  value : Double,
) -> GraphControlError? {
  let index = self.active.slots.index_of(key)
  guard index >= 0 else {
    return Some(self.rejection.unbound_key(self.active.slots, key))
  }
  self.write({ index, }, value)
}

///|
/// Check the whole batch against the active and any pending graph, then set
/// it in order in both. Allocates nothing.
pub fn[K] DspHotSwap::set_all(
  self : DspHotSwap[K],
  batch : ControlBatch[K],
) -> GraphControlError? {
  self.settle()
  let active = self.active
  let rejection = self.rejection
  if active.slots.check_batch(active.raw, batch, rejection) is Some(error) {
    return Some(error)
  }
  if self.pending is Some(next) &&
    next.slots.check_batch(next.raw, batch, rejection) is Some(error) {
    return Some(error)
  }
  active.slots.apply_batch(active.raw, active.cells, batch)
  if self.pending is Some(next) {
    next.slots.apply_batch(next.raw, next.cells, batch)
  }
  None
}

///|
/// What the last control this hot swap rejected was, from whichever graph
/// refused it; see `Dsp::last_rejection`.
pub fn[K] DspHotSwap::last_rejection(
  self : DspHotSwap[K],
) -> GraphRejection[K]? {
  self.rejection.details()
}

///|
/// Create a hot-swap wrapper around an active stereo compiled graph.
pub fn[K] StereoDspHotSwap::from_graph(
  active : StereoDsp[K],
  crossfade_samples~ : Int32 = 0,
) -> StereoDspHotSwap[K] {
  {
    raw: @staging.DspHotSwap::from_graph(active.raw, crossfade_samples~),
    outputs: FixedArray::make(2, AudioBuffer::filled(0)),
    active,
    pending: None,
    rejection: Rejection(active.slots),
  }
}

///|
/// Promote the pending graph once the swap to it has finished.
fn[K] StereoDspHotSwap::settle(self : StereoDspHotSwap[K]) -> Unit {
  if self.pending is Some(next) && !self.raw.is_switching() {
    self.active = next
    self.pending = None
  }
}

///|
/// The graph playing once any swap in flight finishes.
fn[K] StereoDspHotSwap::newest(self : StereoDspHotSwap[K]) -> StereoDsp[K] {
  self.settle()
  match self.pending {
    Some(next) => next
    None => self.active
  }
}

///|
/// Queue a replacement stereo graph for the next `process(...)` call; see
/// `DspHotSwap::queue_swap`.
pub fn[K : Eq] StereoDspHotSwap::queue_swap(
  self : StereoDspHotSwap[K],
  next : StereoDsp[K],
) -> Result[Unit, HotSwapQueueError] {
  self.settle()
  let result = hot_swap_queue_result_from_staging(self.raw.queue_swap(next.raw))
  if result is Ok(_) {
    self.pending = Some(next.rekeyed(self.active.slots.keys))
  }
  result
}

///|
/// Process one block, crossfading between the active and pending stereo graphs
/// when a swap is in flight.
pub fn[K] StereoDspHotSwap::process(
  self : StereoDspHotSwap[K],
  context : DspContext,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
) -> Unit {
  self.outputs[0] = left_output
  self.outputs[1] = right_output
  self.raw.process(context, self.outputs)
}

///|
/// The slot of `key`; see `DspHotSwap::slot`.
pub fn[K : Eq] StereoDspHotSwap::slot(
  self : StereoDspHotSwap[K],
  key : K,
) -> ControlSlot? {
  self.active.slots.slot(key)
}

///|
/// Set every target of `slot` in the active and any pending graph; see
/// `DspHotSwap::write`.
pub fn[K] StereoDspHotSwap::write(
  self : StereoDspHotSwap[K],
  slot : ControlSlot,
  value : Double,
) -> GraphControlError? {
  self.settle()
  let active = self.active
  let rejection = self.rejection
  if active.slots.check(active.raw, slot, value, rejection) is Some(error) {
    return Some(error)
  }
  if self.pending is Some(next) &&
    next.slots.check(next.raw, slot, value, rejection) is Some(error) {
    return Some(error)
  }
  active.slots.apply(active.raw, active.cells, slot, value)
  if self.pending is Some(next) {
    next.slots.apply(next.raw, next.cells, slot, value)
  }
  None
}

///|
/// Resolve `key` and `write` it.
pub fn[K : Eq] StereoDspHotSwap::set(
  self : StereoDspHotSwap[K],
  key : K,
  value : Double,
) -> GraphControlError? {
  let index = self.active.slots.index_of(key)
  guard index >= 0 else {
    return Some(self.rejection.unbound_key(self.active.slots, key))
  }
  self.write({ index, }, value)
}

///|
/// Check the whole batch against the active and any pending graph, then set
/// it in order in both.
pub fn[K] StereoDspHotSwap::set_all(
  self : StereoDspHotSwap[K],
  batch : ControlBatch[K],
) -> GraphControlError? {
  self.settle()
  let active = self.active
  let rejection = self.rejection
  if active.slots.check_batch(active.raw, batch, rejection) is Some(error) {
    return Some(error)
  }
  if self.pending is Some(next) &&
    next.slots.check_batch(next.raw, batch, rejection) is Some(error) {
    return Some(error)
  }
  active.slots.apply_batch(active.raw, active.cells, batch)
  if self.pending is Some(next) {
    next.slots.apply_batch(next.raw, next.cells, batch)
  }
  None
}

///|
/// The last control this hot swap rejected; see `DspHotSwap::last_rejection`.
pub fn[K] StereoDspHotSwap::last_rejection(
  self : StereoDspHotSwap[K],
) -> GraphRejection[K]? {
  self.rejection.details()
}
