///|
/// Shared lifecycle scaffolding for browser graph variants. Each variant
/// reads its samples from the buffers its graph owns.

///|
/// Generic slot parameterised by graph type `T`.
/// Holds the uniform 4-Ref scaffolding and drives rate/block caching.
pub struct GraphSlot[T] {
  graph : @ref.Ref[T?]
  context : @ref.Ref[@moondsp.DspContext?]
  priv sample_rate : @ref.Ref[Double]
  priv block_size : @ref.Ref[Int32]
  priv compile : (@moondsp.DspContext) -> T raise
  /// Why the last build failed, until a build succeeds.
  priv failure : @ref.Ref[String?]
}

///|
pub fn[T] GraphSlot::GraphSlot(
  compile~ : (@moondsp.DspContext) -> T raise,
) -> GraphSlot[T] {
  {
    graph: Ref(None),
    context: Ref(None),
    sample_rate: Ref(0.0),
    block_size: Ref(0),
    compile,
    failure: Ref(None),
  }
}

///|
/// Why the last build of this slot failed, until one succeeds.
pub fn[T] GraphSlot::failure(self : GraphSlot[T]) -> String? {
  self.failure.val
}

///|
/// Ensure the slot is initialized for the given rate/block.
/// Returns true iff the slot is now ready to `process`.
///
/// Invariant: after `ensure` returns true, graph/context/rate/block are all
/// consistent. After it returns false, the slot is reset.
///
/// `on_rebuild` fires when the graph is actually rebuilt (not on cache
/// hit or reset). Use it to reset variant-owned structural state
/// (e.g. a `topo_edit_inserted` flag) whose validity is tied to the
/// specific compiled graph instance.
pub fn[T] GraphSlot::ensure(
  self : GraphSlot[T],
  rate : Double,
  block : Int32,
  on_rebuild~ : () -> Unit = fn() {  },
) -> Bool {
  if block <= 0 {
    self.reset()
    self.failure.val = Some("block size \{block} is not positive")
    return false
  }
  if self.graph.val is Some(_) &&
    self.sample_rate.val == rate &&
    self.block_size.val == block {
    return true
  }
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(rate),
    block_size=block,
  ) catch {
    error => {
      self.reset()
      self.failure.val = Some("\{error}")
      return false
    }
  }
  let g = (self.compile)(ctx) catch {
    error => {
      self.reset()
      self.failure.val = Some(error.to_string())
      return false
    }
  }
  self.failure.val = None
  self.graph.val = Some(g)
  self.context.val = Some(ctx)
  self.sample_rate.val = rate
  self.block_size.val = block
  on_rebuild()
  true
}

///|
pub fn[T] GraphSlot::reset(self : GraphSlot[T]) -> Unit {
  self.graph.val = None
  self.context.val = None
  self.sample_rate.val = 0.0
  self.block_size.val = 0
}

///|
pub fn[T] GraphSlot::graph_val(self : GraphSlot[T]) -> T {
  self.graph.val.unwrap()
}

///|
pub fn[T] GraphSlot::ctx_val(self : GraphSlot[T]) -> @moondsp.DspContext {
  self.context.val.unwrap()
}

///|
/// Bounds-checked sample read. Returns 0.0 for out-of-bounds indices.
pub fn checked_sample(index : Int32, buffer : @moondsp.BufferView) -> Double {
  if index >= 0 && index < buffer.length() {
    buffer.get(index).to_double()
  } else {
    0.0
  }
}
