///|
/// Block-boundary graph hot swap: crossfades from the active graph to a
/// queued one with the same channel count. Controls address the active and
/// any pending graph by the slots of the template of the graph it was made
/// from.
struct DspHotSwap[K] {
  raw : @staging.DspHotSwap
  mut active : Dsp[K]
  mut pending : Dsp[K]?
  /// Why the last control it refused was refused.
  rejection : Rejection[K]
}

///|
/// Create a hot-swap wrapper around an active compiled graph, or raise on a
/// negative `crossfade_samples`. Its output and crossfade buffers are sized
/// by the graph's channel count.
pub fn[K] DspHotSwap::from_graph(
  active : Dsp[K],
  crossfade_samples~ : Int32 = 0,
) -> DspHotSwap[K] raise HotSwapError {
  {
    raw: @staging.DspHotSwap::from_graph(active.raw, crossfade_samples~),
    active,
    pending: None,
    rejection: Rejection(active.slots),
  }
}

///|
/// The channel count of every graph it plays.
pub fn[K] DspHotSwap::channels(self : DspHotSwap[K]) -> Channels {
  self.active.channels()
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
/// Raises when the replacement graph's compile-time sample rate, block
/// capacity or channel count differs from the active graph's, changing
/// nothing.
pub fn[K : Eq] DspHotSwap::queue_swap(
  self : DspHotSwap[K],
  next : Dsp[K],
) -> Unit raise HotSwapQueueError {
  self.settle()
  self.raw.queue_swap(next.raw)
  self.pending = Some(next.rekeyed(self.active.slots.keys))
}

///|
/// Process one block of the context's block size into the buffers `left`
/// and `right` give, crossfading between the active and pending graphs when
/// a swap is in flight. Allocates nothing.
pub fn[K] DspHotSwap::process(
  self : DspHotSwap[K],
  context : DspContext,
) -> Unit {
  self.raw.process(context)
}

///|
/// The output's channel 0 as the last `process` rendered it: the same
/// buffer across swaps. Read it after each `process`; the next one
/// overwrites it.
pub fn[K] DspHotSwap::left(self : DspHotSwap[K]) -> BufferView {
  self.raw.left().view()
}

///|
/// The output's channel 1 as the last `process` rendered it; for a mono
/// output, the buffer `left` gives. Read it after each `process`; the next
/// one overwrites it.
pub fn[K] DspHotSwap::right(self : DspHotSwap[K]) -> BufferView {
  self.raw.right().view()
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// process() call, by the graphs it rendered and by the crossfade mixing
/// them. Returns 0 if output was clean.
pub fn[K] DspHotSwap::last_sanitized_count(self : DspHotSwap[K]) -> Int32 {
  self.raw.last_sanitized_count()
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
