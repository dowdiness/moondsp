///|
/// Shared lifecycle scaffolding for browser graph variants. Each variant
/// reads its samples from the buffers its graph owns.

///|
priv enum SlotState[T] {
  Empty
  Failed(String)
  Ready(graph~ : T, sample_rate~ : Double, block_size~ : Int32)
}

///|
/// Generic slot parameterised by graph type `T`.
/// Encodes empty, failed, and ready states as a single sum type so
/// graph/rate/block are always consistent by construction.
pub struct GraphSlot[T] {
  priv mut state : SlotState[T]
  priv compile : (@moondsp.DspContext) -> T raise
}

///|
pub fn[T] GraphSlot::GraphSlot(
  compile~ : (@moondsp.DspContext) -> T raise,
) -> GraphSlot[T] {
  { state: Empty, compile, }
}

///|
/// The compiled graph when ready, or `None` when empty or failed.
pub fn[T] GraphSlot::graph(self : GraphSlot[T]) -> T? {
  match self.state {
    Ready(graph~, ..) => Some(graph)
    Empty | Failed(_) => None
  }
}

///|
/// Why the last build of this slot failed, until a build succeeds or resets.
pub fn[T] GraphSlot::failure(self : GraphSlot[T]) -> String? {
  match self.state {
    Failed(reason) => Some(reason)
    Empty | Ready(..) => None
  }
}

///|
/// Ensure the slot is initialized for the given rate/block.
/// Returns `Some(graph)` when ready to `process`, or `None` on failure
/// (recording the reason in `Failed(...)`).
///
/// `on_rebuild` fires when the graph is actually rebuilt (not on cache
/// hit or failure). Use it to reset variant-owned structural state
/// (e.g. a `topo_edit_inserted` flag) whose validity is tied to the
/// specific compiled graph instance.
pub fn[T] GraphSlot::ensure(
  self : GraphSlot[T],
  rate : Double,
  block : Int32,
  on_rebuild~ : () -> Unit = fn() {  },
) -> T? {
  if block <= 0 {
    self.state = Failed("block size \{block} is not positive")
    return None
  }
  if self.state is Ready(graph~, sample_rate~, block_size~) &&
    sample_rate == rate &&
    block_size == block {
    return Some(graph)
  }
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(rate),
    block_size=block,
  ) catch {
    error => {
      self.state = Failed("\{error}")
      return None
    }
  }
  let graph = (self.compile)(ctx) catch {
    error => {
      self.state = Failed(error.to_string())
      return None
    }
  }
  self.state = Ready(graph~, sample_rate=rate, block_size=block)
  on_rebuild()
  Some(graph)
}

///|
pub fn[T] GraphSlot::reset(self : GraphSlot[T]) -> Unit {
  self.state = Empty
}

///|
/// Bounds-checked sample read. Returns 0.0 for out-of-bounds indices.
pub fn checked_sample(index : Int32, buffer : ArrayView[Float]) -> Double {
  if index >= 0 && index < buffer.length() {
    buffer[index].to_double()
  } else {
    0.0
  }
}
