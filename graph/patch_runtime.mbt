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
pub impl Show for PatchSwapError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend PatchSwapError with Show::{to_string, output}

///|
/// One compiled graph instance paired with its template bindings and keyed slot
/// table.
priv struct CompiledInstance[K] {
  raw : @runtime.CompiledGraph
  bindings : BindingMap[K]
  slots : SlotTable[K]
}

///|
fn[K] CompiledInstance::compile(
  template : BoundTemplate[K],
  context : DspContext,
  glides~ : Bool,
  channels? : Channels,
) -> CompiledInstance[K] raise PatchCompileError {
  let raw = @runtime.CompiledGraph::compile(
    template.graph.raw(),
    context,
    is_set=template.bindings.settable(),
    glides~,
    channels?,
  )
  { raw, bindings: template.bindings, slots: template.bindings.slots, }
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
    { raw: self.raw, bindings: self.bindings, slots, }
  }
}

///|
fn[K] CompiledInstance::reset(self : CompiledInstance[K]) -> Unit {
  self.raw.reset_runtime_state()
}

///|
/// Pending replacement state queued by `swap(...)` and released (`None`,
/// zero-allocation) once it settles on a subsequent `process()`, `swap()`, or
/// `reset()`.
priv enum PendingSwap[K] {
  /// Immediate cut on the next valid `process()` — allocates no mix buffers.
  Cut(CompiledInstance[K])
  /// Equal-power crossfade over a positive sample count.
  Crossfade(crossfader~ : @staging.Crossfader, pending~ : CompiledInstance[K])
}

///|
/// Executable buffer-based DSP patch runtime compiled from a `Patch[K]`, its
/// controls addressed by key `K`. Supports optional block-boundary hot swaps
/// (`swap`) with lazy crossfade buffer allocation; non-swapping runtimes and
/// zero-sample cuts pay zero crossfade memory or copy overhead.
struct PatchRuntime[K] {
  mut active : CompiledInstance[K]
  mut swap_state : PendingSwap[K]?
  rejection : Rejection[K]
  context : DspContext
  glides : Bool
}

///|
/// Refuse what `PatchRuntime(self, context)` would refuse, without making it.
pub fn[K] Patch::check(
  self : Patch[K],
  context : DspContext,
) -> Unit raise PatchCompileError {
  let { graph, bindings, } = self.template
  @runtime.CompiledGraph::check(
    graph.raw(),
    context,
    is_set=bindings.settable(),
  )
}

///|
/// Compile `patch` into an executable `PatchRuntime[K]` for `context`.
/// Given `channels`, an output with another channel count is rejected; omitted,
/// the output's channel count is inferred. With `glides`, each `PatchBuilder::param`
/// goes to a new value in a straight line during a block, so that nothing clicks.
/// Without it, only one that a time of `Signal::ago` is calculated from does.
pub fn[K] PatchRuntime::PatchRuntime(
  patch : Patch[K],
  context : DspContext,
  glides~ : Bool = false,
  channels? : Channels,
) -> PatchRuntime[K] raise PatchCompileError {
  let active = CompiledInstance::compile(
    patch.template,
    context,
    glides~,
    channels?,
  )
  {
    active,
    swap_state: None,
    rejection: Rejection(active.slots),
    context,
    glides,
  }
}

///|
/// Another runtime of the patch that this one plays, as the constructor makes it: with
/// the values of the patch and nothing of what this one was told or played. Much quicker
/// than the constructor.
#internal(voice_body)
pub fn[K] PatchRuntime::another(self : PatchRuntime[K]) -> PatchRuntime[K] {
  let { context, glides, .. } = self
  let current = self.current_instance()
  let active = { ..current, raw: current.raw.another(), }
  {
    active,
    swap_state: None,
    rejection: Rejection(active.slots),
    context,
    glides,
  }
}

///|
/// Promote the pending patch once its crossfade has finished. Allocates
/// nothing.
fn[K] PatchRuntime::settle(self : PatchRuntime[K]) -> Unit {
  match self.swap_state {
    Some(Crossfade(crossfader~, pending~)) if !crossfader.is_active() => {
      self.active = pending
      self.swap_state = None
    }
    _ => ()
  }
}

///|
/// The instance currently authoritative for metadata and control lookup,
/// without discarding a finished `Crossfader`'s final mixed output block.
fn[K] PatchRuntime::current_instance(
  self : PatchRuntime[K],
) -> CompiledInstance[K] {
  match self.swap_state {
    Some(Crossfade(crossfader~, pending~)) if !crossfader.is_active() => pending
    _ => self.active
  }
}

///|
/// Whether a queued replacement patch is still taking over.
pub fn[K] PatchRuntime::is_switching(self : PatchRuntime[K]) -> Bool {
  match self.swap_state {
    None => false
    Some(Cut(_)) => true
    Some(Crossfade(crossfader~, ..)) => crossfader.is_active()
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
    glides=self.glides,
    channels=active.raw.channels(),
  ) catch {
    error => raise RecompileRejected(error)
  }
  let pending = compiled.rekeyed(active.slots.keys)
  if crossfade_samples == 0 {
    self.swap_state = Some(Cut(pending))
  } else {
    let crossfader = @staging.Crossfader(
      active.raw,
      pending.raw,
      length=crossfade_samples,
    )
    self.swap_state = Some(Crossfade(crossfader~, pending~))
  }
}

///|
/// Render one full block of the compiled buffer capacity into `left` and
/// `right`, crossfading when a swap is in flight. Allocates nothing.
pub fn[K] PatchRuntime::process(self : PatchRuntime[K]) -> Unit {
  self.settle()
  match self.swap_state {
    None => self.active.raw.process()
    Some(Cut(pending)) => {
      self.active = pending
      self.swap_state = None
      self.active.raw.process()
    }
    Some(Crossfade(crossfader~, ..)) => crossfader.process()
  }
}

///|
/// Feed `frames` samples from `left` and `right` buffers and render `frames`.
/// Allocates nothing (avoids view construction on WasmGC hot paths).
#internal(voice_body)
pub fn[K] PatchRuntime::feed_buffers(
  self : PatchRuntime[K],
  left : @dsp.AudioBuffer,
  right : @dsp.AudioBuffer,
  frames : Int32,
) -> Bool {
  self.active.raw.set_external_input_buffers(left, right, frames)
  match self.swap_state {
    Some(Cut(pending)) =>
      pending.raw.set_external_input_buffers(left, right, frames)
    Some(Crossfade(pending~, ..)) =>
      pending.raw.set_external_input_buffers(left, right, frames)
    None => ()
  }
  self.process_frames(frames)
}

///|
/// Feed an external audio block (`input`) and render `input.length()` frames.
/// Allocates nothing.
pub fn[K] PatchRuntime::feed(
  self : PatchRuntime[K],
  input : @dsp.StereoView,
) -> Bool {
  self.active.raw.set_external_input(input)
  match self.swap_state {
    Some(Cut(pending)) => pending.raw.set_external_input(input)
    Some(Crossfade(pending~, ..)) => pending.raw.set_external_input(input)
    None => ()
  }
  self.process_frames(input.length())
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
    Some(Cut(pending)) =>
      if frames <= 0 || frames > self.context.block_size {
        self.active.raw.process_frames(frames)
      } else {
        self.active = pending
        self.swap_state = None
        self.active.raw.process_frames(frames)
      }
    Some(Crossfade(crossfader~, ..)) => crossfader.process_frames(frames)
  }
}

///|
/// Read-only stereo view of the last rendered block (`left` and `right`).
/// For a mono patch, both channels view the mono output buffer.
pub fn[K] PatchRuntime::output(self : PatchRuntime[K]) -> @dsp.StereoView {
  match self.swap_state {
    Some(Crossfade(crossfader~, ..)) if crossfader.has_output() =>
      crossfader.output()
    _ => self.active.raw.output()
  }
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// `process()` call. Returns 0 if output was clean.
pub fn[K] PatchRuntime::last_sanitized_count(self : PatchRuntime[K]) -> Int32 {
  match self.swap_state {
    Some(Crossfade(crossfader~, ..)) if crossfader.has_output() =>
      crossfader.last_sanitized_count()
    _ => self.active.raw.last_sanitized_count()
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
/// Layout of the last rendered signal, as distinct from the compiled capacity.
pub fn[K] PatchRuntime::rendered_channels(self : PatchRuntime[K]) -> Channels {
  match self.swap_state {
    Some(Crossfade(crossfader~, pending~)) if crossfader.has_output() &&
      pending.raw.rendered_channels() is Stereo => Stereo
    _ => self.active.raw.rendered_channels()
  }
}

///|
/// Returns true when a voice using this compiled patch can be safely reclaimed.
///
/// Two-stage check:
/// 1. Every `adsr` and `decay` has ended
/// 2. Both channels have stayed within 0.0001 of silence for a full
///    configured block, even when rendered in shorter pieces.
///
/// Returns `false` while a hot-swap is queued or crossfading.
pub fn[K] PatchRuntime::has_finished(self : PatchRuntime[K]) -> Bool {
  match self.swap_state {
    None => self.active.raw.is_voice_finished()
    Some(Cut(_)) => false
    Some(Crossfade(crossfader~, pending~)) =>
      if crossfader.is_active() {
        false
      } else {
        pending.raw.is_voice_finished()
      }
  }
}

///|
/// Say whether what plays into it is over, for a patch that no gate tells. Loops of
/// `Signal::ago` then fade out, unless they do so fast enough by themselves. Allocates
/// nothing.
#internal(places)
pub fn[K] PatchRuntime::release_loops(
  self : PatchRuntime[K],
  is_released : Bool,
) -> Unit {
  self.active.raw.release_loops(is_released)
  match self.swap_state {
    Some(Cut(pending)) | Some(Crossfade(pending~, ..)) =>
      pending.raw.release_loops(is_released)
    None => ()
  }
}

///|
/// Say that a note starts, for a patch that all notes go through and no gate tells. Every
/// `PatchBuilder::shape` starts from 0. Allocates nothing.
#internal(places)
pub fn[K] PatchRuntime::start_shapes(self : PatchRuntime[K]) -> Unit {
  self.active.raw.start_shapes()
  match self.swap_state {
    Some(Cut(pending)) | Some(Crossfade(pending~, ..)) =>
      pending.raw.start_shapes()
    None => ()
  }
}

///|
/// Say that no note is held any more that `start_shapes` told. Allocates nothing.
#internal(places)
pub fn[K] PatchRuntime::end_shapes(self : PatchRuntime[K]) -> Unit {
  self.active.raw.end_shapes()
  match self.swap_state {
    Some(Cut(pending)) | Some(Crossfade(pending~, ..)) =>
      pending.raw.end_shapes()
    None => ()
  }
}

///|
/// Reset mutable runtime state and restore compile-time node parameters.
/// If a swap is queued or in flight, promotes the pending patch and resets it.
pub fn[K] PatchRuntime::reset(self : PatchRuntime[K]) -> Unit {
  match self.swap_state {
    Some(Cut(pending)) | Some(Crossfade(pending~, ..)) => {
      self.active = pending
      self.swap_state = None
    }
    None => ()
  }
  self.active.reset()
}

///|
/// Mark the waveforms this runtime's sample players still play in a scan of
/// their store (`SampleStore::scan`, ADR-0026). Allocates nothing.
pub fn[K] PatchRuntime::mark_samples(self : PatchRuntime[K]) -> Unit {
  match self.swap_state {
    None => self.active.raw.mark_samples()
    Some(Cut(pending)) => {
      self.active.raw.mark_samples()
      pending.raw.mark_samples()
    }
    Some(Crossfade(crossfader~, pending~)) => {
      if crossfader.is_active() {
        self.active.raw.mark_samples()
      }
      pending.raw.mark_samples()
    }
  }
}

///|
/// This running patch, with keyed writes addressed by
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
    Some(Cut(pending)) => Some(Cut(pending.rebind(patch)))
    Some(Crossfade(crossfader~, pending~)) =>
      Some(Crossfade(crossfader~, pending=pending.rebind(patch)))
  }
  {
    active,
    swap_state,
    rejection: Rejection(active.slots),
    context: self.context,
    glides: self.glides,
  }
}
