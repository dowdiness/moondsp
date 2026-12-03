///|
/// Block-boundary mono graph hot swap: crossfades from the active graph to a
/// queued one. Controls address the active and any pending graph by key.
struct DspHotSwap[K] {
  raw : @staging.DspHotSwap
  mut active : Dsp[K]
  mut pending : Dsp[K]?
}

///|
/// Terminal-stereo counterpart of `DspHotSwap`.
struct StereoDspHotSwap[K] {
  raw : @staging.StereoDspHotSwap
  mut active : StereoDsp[K]
  mut pending : StereoDsp[K]?
}

///|
/// Failure reason for result-typed hot-swap queue APIs.
#derive(Debug)
pub(all) enum HotSwapQueueError {
  SampleRateMismatch(Double, Double)
  BlockCapacityMismatch(Int32, Int32)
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
    active,
    pending: None,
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
/// Queue a replacement graph for the next `process(...)` call.
///
/// Returns an error when the replacement graph is incompatible with the active
/// graph's compile-time sample rate or block capacity.
pub fn[K] DspHotSwap::queue_swap(
  self : DspHotSwap[K],
  next : Dsp[K],
) -> Result[Unit, HotSwapQueueError] {
  self.settle()
  let result = hot_swap_queue_result_from_staging(self.raw.queue_swap(next.raw))
  if result is Ok(_) {
    self.pending = Some(next)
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
  self.raw.process(context, output)
}

///|
/// Set every target of `key` in the active and any pending graph.
pub fn[K : Eq] DspHotSwap::set(
  self : DspHotSwap[K],
  key : K,
  value : Double,
) -> Result[Unit, GraphControlError[K]] {
  self.settle()
  let active = self.active
  if active.template.check(active.raw.raw_graph(), key, value) is Some(error) {
    return Err(error)
  }
  if self.pending is Some(next) &&
    next.template.check(next.raw.raw_graph(), key, value) is Some(error) {
    return Err(error)
  }
  active.template.apply(active.raw.raw_graph(), key, value)
  if self.pending is Some(next) {
    next.template.apply(next.raw.raw_graph(), key, value)
  }
  Ok(())
}

///|
/// Check every control against the active and any pending graph, then set
/// them in order in both.
pub fn[K : Eq] DspHotSwap::set_all(
  self : DspHotSwap[K],
  controls : Array[(K, Double)],
) -> Result[Unit, GraphControlError[K]] {
  self.settle()
  let active = self.active
  if active.template.check_all(active.raw.raw_graph(), controls) is Some(error) {
    return Err(error)
  }
  if self.pending is Some(next) &&
    next.template.check_all(next.raw.raw_graph(), controls) is Some(error) {
    return Err(error)
  }
  active.template.apply_all(active.raw.raw_graph(), controls)
  if self.pending is Some(next) {
    next.template.apply_all(next.raw.raw_graph(), controls)
  }
  Ok(())
}

///|
/// Create a hot-swap wrapper around an active stereo compiled graph.
pub fn[K] StereoDspHotSwap::from_graph(
  active : StereoDsp[K],
  crossfade_samples~ : Int32 = 0,
) -> StereoDspHotSwap[K] {
  {
    raw: @staging.StereoDspHotSwap::from_graph(active.raw, crossfade_samples~),
    active,
    pending: None,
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
/// Queue a replacement stereo graph for the next `process(...)` call.
///
/// Returns an error when the replacement graph is incompatible with the active
/// graph's compile-time sample rate or block capacity.
pub fn[K] StereoDspHotSwap::queue_swap(
  self : StereoDspHotSwap[K],
  next : StereoDsp[K],
) -> Result[Unit, HotSwapQueueError] {
  self.settle()
  let result = hot_swap_queue_result_from_staging(self.raw.queue_swap(next.raw))
  if result is Ok(_) {
    self.pending = Some(next)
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
  self.raw.process(context, left_output, right_output)
}

///|
/// Set every target of `key` in the active and any pending graph; see
/// `DspHotSwap::set`.
pub fn[K : Eq] StereoDspHotSwap::set(
  self : StereoDspHotSwap[K],
  key : K,
  value : Double,
) -> Result[Unit, GraphControlError[K]] {
  self.settle()
  let active = self.active
  if active.template.check(active.raw.raw_graph(), key, value) is Some(error) {
    return Err(error)
  }
  if self.pending is Some(next) &&
    next.template.check(next.raw.raw_graph(), key, value) is Some(error) {
    return Err(error)
  }
  active.template.apply(active.raw.raw_graph(), key, value)
  if self.pending is Some(next) {
    next.template.apply(next.raw.raw_graph(), key, value)
  }
  Ok(())
}

///|
/// Check every control against the active and any pending graph, then set
/// them in order in both.
pub fn[K : Eq] StereoDspHotSwap::set_all(
  self : StereoDspHotSwap[K],
  controls : Array[(K, Double)],
) -> Result[Unit, GraphControlError[K]] {
  self.settle()
  let active = self.active
  if active.template.check_all(active.raw.raw_graph(), controls) is Some(error) {
    return Err(error)
  }
  if self.pending is Some(next) &&
    next.template.check_all(next.raw.raw_graph(), controls) is Some(error) {
    return Err(error)
  }
  active.template.apply_all(active.raw.raw_graph(), controls)
  if self.pending is Some(next) {
    next.template.apply_all(next.raw.raw_graph(), controls)
  }
  Ok(())
}
