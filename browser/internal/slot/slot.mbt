///|
/// Shared lifecycle scaffolding for browser graph variants.
///
/// `Output` is a two-method capability trait — the only methods whose
/// signatures are uniform across mono and stereo. Structurally-different
/// sample accessors live on concrete `MonoOut` / `StereoOut` types,
/// preserving compile-time shape safety.

///|
pub trait Output {
  fn reset(Self) -> Unit
  fn allocate(Self, block_size : Int32) -> Unit
}

///|
/// Single-buffer output used by mono graph variants. `outputs` is built once
/// and handed to `process` every block; `allocate` and `reset` only replace
/// its buffer.
pub struct MonoOut {
  priv outputs : FixedArray[@moondsp.AudioBuffer]
}

///|
pub fn MonoOut::MonoOut() -> MonoOut {
  { outputs: [@moondsp.AudioBuffer::filled(0)], }
}

///|
pub impl Output for MonoOut with fn reset(self) {
  self.outputs[0] = @moondsp.AudioBuffer::filled(0)
}

///|
pub extend MonoOut with Output::{reset, allocate}

///|
pub impl Output for MonoOut with fn allocate(self, n) {
  self.outputs[0] = @moondsp.AudioBuffer::filled(n)
}

///|
/// The one-buffer array a mono graph renders into.
pub fn MonoOut::outputs(self : MonoOut) -> FixedArray[@moondsp.AudioBuffer] {
  self.outputs
}

///|
pub fn MonoOut::sample(self : MonoOut, index : Int32) -> Double {
  checked_sample(index, self.outputs[0])
}

///|
/// Paired-buffer output used by stereo graph variants: `outputs` holds the
/// left then the right buffer, built once like `MonoOut`'s.
pub struct StereoOut {
  priv outputs : FixedArray[@moondsp.AudioBuffer]
}

///|
pub fn StereoOut::StereoOut() -> StereoOut {
  {
    outputs: [@moondsp.AudioBuffer::filled(0), @moondsp.AudioBuffer::filled(0)],
  }
}

///|
pub impl Output for StereoOut with fn reset(self) {
  self.outputs[0] = @moondsp.AudioBuffer::filled(0)
  self.outputs[1] = @moondsp.AudioBuffer::filled(0)
}

///|
pub extend StereoOut with Output::{reset, allocate}

///|
pub impl Output for StereoOut with fn allocate(self, n) {
  self.outputs[0] = @moondsp.AudioBuffer::filled(n)
  self.outputs[1] = @moondsp.AudioBuffer::filled(n)
}

///|
/// The left-then-right array a stereo graph renders into.
pub fn StereoOut::outputs(self : StereoOut) -> FixedArray[@moondsp.AudioBuffer] {
  self.outputs
}

///|
/// Concrete stereo API — NOT on the trait. Type-safe: calling
/// `mono.left_sample(i)` would fail to compile.
pub fn StereoOut::left_sample(self : StereoOut, index : Int32) -> Double {
  checked_sample(index, self.outputs[0])
}

///|
pub fn StereoOut::right_sample(self : StereoOut, index : Int32) -> Double {
  checked_sample(index, self.outputs[1])
}

///|
/// Generic slot parameterised by graph type `T` and output shape `O`.
/// Holds the uniform 5-Ref scaffolding and drives rate/block caching.
pub struct GraphSlot[T, O] {
  graph : @ref.Ref[T?]
  context : @ref.Ref[@moondsp.DspContext?]
  output : O
  priv sample_rate : @ref.Ref[Double]
  priv block_size : @ref.Ref[Int32]
  priv compile : (@moondsp.DspContext) -> T?
}

///|
pub fn[T, O] GraphSlot::GraphSlot(
  output~ : O,
  compile~ : (@moondsp.DspContext) -> T?,
) -> GraphSlot[T, O] {
  {
    graph: Ref(None),
    context: Ref(None),
    output,
    sample_rate: Ref(0.0),
    block_size: Ref(0),
    compile,
  }
}

///|
/// Ensure the slot is initialized for the given rate/block.
/// Returns true iff the slot is now ready to `process`.
///
/// Invariant: after `ensure` returns true, graph/context/output/rate/block
/// are all consistent. After it returns false, the slot is reset.
/// Allocation happens BEFORE publishing graph/context so that a failing
/// allocator leaves the slot cleared rather than half-initialized.
///
/// `on_rebuild` fires when the graph is actually rebuilt (not on cache
/// hit or reset). Use it to reset variant-owned structural state
/// (e.g. a `topo_edit_inserted` flag) whose validity is tied to the
/// specific compiled graph instance.
pub fn[T, O : Output] GraphSlot::ensure(
  self : GraphSlot[T, O],
  rate : Double,
  block : Int32,
  on_rebuild~ : () -> Unit = fn() {  },
) -> Bool {
  if block <= 0 {
    self.reset()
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
    _ => {
      self.reset()
      return false
    }
  }
  match (self.compile)(ctx) {
    Some(g) => {
      self.output.allocate(block)
      self.graph.val = Some(g)
      self.context.val = Some(ctx)
      self.sample_rate.val = rate
      self.block_size.val = block
      on_rebuild()
      true
    }
    None => {
      self.reset()
      false
    }
  }
}

///|
pub fn[T, O : Output] GraphSlot::reset(self : GraphSlot[T, O]) -> Unit {
  self.graph.val = None
  self.context.val = None
  self.output.reset()
  self.sample_rate.val = 0.0
  self.block_size.val = 0
}

///|
pub fn[T, O] GraphSlot::graph_val(self : GraphSlot[T, O]) -> T {
  self.graph.val.unwrap()
}

///|
pub fn[T, O] GraphSlot::ctx_val(self : GraphSlot[T, O]) -> @moondsp.DspContext {
  self.context.val.unwrap()
}

///|
/// Bounds-checked sample read. Returns 0.0 for out-of-bounds indices, which
/// covers a reset or never-allocated (empty) buffer. Shared by
/// `MonoOut::sample` / `StereoOut::*_sample`.
fn checked_sample(index : Int32, buffer : @moondsp.AudioBuffer) -> Double {
  if index >= 0 && index < buffer.length() {
    buffer.get(index)
  } else {
    0.0
  }
}
