///|
/// Why a live swap cannot be queued on a `PatchRuntime`.
#derive(Debug)
pub(all) suberror PatchSwapError {
  PendingSwap
  /// The crossfade length must be non-negative.
  NegativeCrossfade(Int32)
  /// The replacement patch does not compile.
  RecompileRejected(PatchCompileError)
}

///|
pub extend PatchSwapError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for PatchSwapError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend PatchSwapError with Show::{to_string, output}

///|
/// One compiled graph instance paired with its template bindings, keyed slot
/// table, and host value cells.
priv struct CompiledInstance[K] {
  raw : @runtime.CompiledGraph
  bindings : BindingMap[K]
  slots : SlotTable[K]
  cells : FixedArray[Double]
}

///|
fn[K] CompiledInstance::compile(
  template : BoundTemplate[K],
  context : DspContext,
  channels? : Channels,
) -> CompiledInstance[K] raise PatchCompileError {
  let raw = @runtime.CompiledGraph::compile(
    template.graph.raw(),
    context,
    channels?,
  )
  {
    raw,
    bindings: template.bindings,
    slots: template.bindings.slots,
    cells: template.bindings.initial_cells(),
  }
}

///|
fn[K : Eq] CompiledInstance::rebind(
  self : CompiledInstance[K],
  patch : Patch[K],
) -> CompiledInstance[K] {
  {
    raw: self.raw,
    bindings: self.bindings,
    slots: self.bindings.slots.rekey(patch.template.bindings.slots.keys),
    cells: self.cells,
  }
}

///|
fn[K : Eq] CompiledInstance::rekeyed(
  self : CompiledInstance[K],
  keys : ReadOnlyArray[K],
) -> CompiledInstance[K] {
  let slots = self.slots.rekey(keys)
  if physical_equal(slots, self.slots) {
    self
  } else {
    { raw: self.raw, bindings: self.bindings, slots, cells: self.cells, }
  }
}

///|
fn[K] CompiledInstance::reset(self : CompiledInstance[K]) -> Unit {
  self.raw.reset_runtime_state()
  self.bindings.reset_cells(self.cells)
}

///|
/// Active hot-swap state allocated lazily on `swap(...)` and released once the
/// swap settles on a subsequent `process()`, `swap()`, or `reset()`.
priv struct PendingSwap[K] {
  hot_swap : @staging.DspHotSwap
  pending : CompiledInstance[K]
}

///|
/// Executable buffer-based DSP patch runtime compiled from a `Patch[K]`, its
/// controls addressed by key `K`. Supports optional block-boundary hot swaps
/// (`swap`) with lazy crossfade buffer allocation; non-swapping runtimes pay
/// zero crossfade memory or copy overhead.
pub struct PatchRuntime[K] {
  priv mut active : CompiledInstance[K]
  priv mut swap_state : PendingSwap[K]?
  priv rejection : Rejection[K]
  priv context : DspContext
}

///|
/// Compile `patch` into an executable `PatchRuntime[K]` for `context`.
/// Given `channels`, an output with another channel count is rejected; omitted,
/// the output's channel count is inferred.
pub fn[K] PatchRuntime::PatchRuntime(
  patch : Patch[K],
  context : DspContext,
  channels? : Channels,
) -> PatchRuntime[K] raise PatchCompileError {
  let active = CompiledInstance::compile(patch.template, context, channels?)
  { active, swap_state: None, rejection: Rejection(active.slots), context, }
}

///|
/// Promote the pending patch once the swap to it has finished. Allocates
/// nothing.
fn[K] PatchRuntime::settle(self : PatchRuntime[K]) -> Unit {
  if self.swap_state is Some(s) && !s.hot_swap.is_switching() {
    self.active = s.pending
    self.swap_state = None
  }
}

///|
/// The instance currently authoritative for metadata and control lookup,
/// without discarding `hot_swap`'s final crossfaded output block.
fn[K] PatchRuntime::current_instance(
  self : PatchRuntime[K],
) -> CompiledInstance[K] {
  match self.swap_state {
    Some(s) if !s.hot_swap.is_switching() => s.pending
    _ => self.active
  }
}

///|
/// Whether a queued replacement patch is still taking over.
pub fn[K] PatchRuntime::is_switching(self : PatchRuntime[K]) -> Bool {
  match self.swap_state {
    Some(s) => s.hot_swap.is_switching()
    None => false
  }
}

///|
/// Compile and queue a replacement `Patch[K]` for the next `process(...)`
/// block boundary, optionally crossfading over `crossfade_samples` samples
/// while keeping control handles bound to the initial patch's key slots.
pub fn[K : Eq] PatchRuntime::swap(
  self : PatchRuntime[K],
  next : Patch[K],
  crossfade_samples~ : Int32 = 0,
) -> Unit raise PatchSwapError {
  guard crossfade_samples >= 0 else {
    raise NegativeCrossfade(crossfade_samples)
  }
  self.settle()
  guard self.swap_state is None else { raise PendingSwap }
  let active = self.active
  let compiled = CompiledInstance::compile(
    next.template,
    self.context,
    channels=active.raw.channels(),
  ) catch {
    error => raise RecompileRejected(error)
  }
  let hot_swap = try! @staging.DspHotSwap::from_graph(
    active.raw,
    crossfade_samples~,
  )
  copy_audio_buffer(active.raw.left(), hot_swap.left())
  if active.raw.channels() is Stereo {
    copy_audio_buffer(active.raw.right(), hot_swap.right())
  }
  try! hot_swap.queue_swap(compiled.raw)
  self.swap_state = Some({
    hot_swap,
    pending: compiled.rekeyed(active.slots.keys),
  })
}

///|
fn copy_audio_buffer(src : @dsp.AudioBuffer, dst : @dsp.AudioBuffer) -> Unit {
  for index in 0..<dst.length() {
    dst.set(index, src.get(index))
  }
}

///|
/// Render one full block of the compiled buffer capacity into `left` and
/// `right`, crossfading when a swap is in flight. Allocates nothing.
pub fn[K] PatchRuntime::process(self : PatchRuntime[K]) -> Unit {
  self.settle()
  match self.swap_state {
    None => self.active.raw.process()
    Some(s) => s.hot_swap.process()
  }
}

///|
/// Render `frames` samples into `left` and `right` (followed by zeros up to
/// the compiled capacity), returning `true` when `0 < frames <= capacity`, or
/// `false` (clearing output to silence) when `frames` is out of range.
/// Allocates nothing.
pub fn[K] PatchRuntime::process_frames(
  self : PatchRuntime[K],
  frames : Int32,
) -> Bool {
  self.settle()
  match self.swap_state {
    None => self.active.raw.process_frames(frames)
    Some(s) => s.hot_swap.process_frames(frames)
  }
}

///|
/// The output's channel 0 as the last `process` rendered it. Read it after
/// each `process`; the next one overwrites it.
pub fn[K] PatchRuntime::left(self : PatchRuntime[K]) -> ArrayView[Float] {
  match self.swap_state {
    None => self.active.raw.left().as_view()
    Some(s) => s.hot_swap.left().as_view()
  }
}

///|
/// The output's channel 1 as the last `process` rendered it; for a mono
/// output, the buffer `left` gives. Read it after each `process`; the next
/// one overwrites it.
pub fn[K] PatchRuntime::right(self : PatchRuntime[K]) -> ArrayView[Float] {
  match self.swap_state {
    None => self.active.raw.right().as_view()
    Some(s) => s.hot_swap.right().as_view()
  }
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// `process()` call. Returns 0 if output was clean.
pub fn[K] PatchRuntime::last_sanitized_count(self : PatchRuntime[K]) -> Int32 {
  match self.swap_state {
    None => self.active.raw.last_sanitized_count()
    Some(s) => s.hot_swap.last_sanitized_count()
  }
}

///|
/// True when the active compiled patch has a cycle, whose nodes render sample
/// by sample.
pub fn[K] PatchRuntime::has_feedback_edges(self : PatchRuntime[K]) -> Bool {
  self.current_instance().raw.has_feedback_edges()
}

///|
/// The output's channel count.
pub fn[K] PatchRuntime::channels(self : PatchRuntime[K]) -> Channels {
  self.active.raw.channels()
}

///|
/// Returns true when a voice using this compiled patch can be safely reclaimed.
///
/// Two-stage check:
/// 1. All ADSR nodes must be in Idle stage (envelope has finished)
/// 2. The last output buffer must be silent (all samples below threshold)
///
/// Returns `false` while a hot-swap crossfade is still in flight.
pub fn[K] PatchRuntime::has_finished(self : PatchRuntime[K]) -> Bool {
  match self.swap_state {
    Some(s) if s.hot_swap.is_switching() => false
    Some(s) => s.pending.raw.is_voice_finished()
    None => self.active.raw.is_voice_finished()
  }
}

///|
/// Reset mutable runtime state and restore compile-time node parameters.
/// If a swap is queued or in flight, promotes the pending patch and resets it.
pub fn[K] PatchRuntime::reset(self : PatchRuntime[K]) -> Unit {
  if self.swap_state is Some(s) {
    self.active = s.pending
    self.swap_state = None
  }
  self.active.reset()
}

///|
/// Mark the waveforms this runtime's sample players still play in a scan of
/// their store (`SampleStore::scan`, ADR-0026). Allocates nothing.
pub fn[K] PatchRuntime::mark_samples(self : PatchRuntime[K]) -> Unit {
  match self.swap_state {
    None => self.active.raw.mark_samples()
    Some(s) => {
      if s.hot_swap.is_switching() {
        self.active.raw.mark_samples()
      }
      s.pending.raw.mark_samples()
    }
  }
}

///|
/// This running patch, its cells included, with keyed writes addressed by
/// the slots of `patch`: slot `i` sets what this patch's template binds
/// to the key `patch` binds at slot `i`, and a key it does not bind
/// reports `UnknownKey`. Its rejections are its own. A voice still playing
/// an older template takes writes staged for the newer one through it.
/// Allocates.
pub fn[K : Eq] PatchRuntime::rebind(
  self : PatchRuntime[K],
  patch : Patch[K],
) -> PatchRuntime[K] {
  let active = self.active.rebind(patch)
  let swap_state : PendingSwap[K]? = match self.swap_state {
    None => None
    Some(s) => Some({ hot_swap: s.hot_swap, pending: s.pending.rebind(patch), })
  }
  {
    active,
    swap_state,
    rejection: Rejection(active.slots),
    context: self.context,
  }
}
