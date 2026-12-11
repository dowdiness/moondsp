///|
/// Why a `LivePatch` cannot be created.
#derive(Debug)
pub(all) suberror LivePatchError {
  /// The patch's graph does not compile.
  Compile(PatchCompileError)
  /// The crossfade length must be non-negative.
  NegativeCrossfade(Int32)
}

///|
pub extend LivePatchError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for LivePatchError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend LivePatchError with Show::{to_string, output}

///|
/// Why a live swap cannot be queued on a `LivePatch`.
#derive(Debug)
pub(all) suberror LivePatchSwapError {
  PendingSwap
  /// The replacement patch does not compile.
  RecompileRejected(PatchCompileError)
}

///|
pub extend LivePatchSwapError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for LivePatchSwapError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend LivePatchSwapError with Show::{to_string, output}

///|
/// Explicit state machine for `LivePatch`: either playing a single steady patch
/// or crossfading from `active` to `pending`.
priv enum LiveState[K] {
  Steady(AudioPatch[K])
  Switching(active~ : AudioPatch[K], pending~ : AudioPatch[K])
}

///|
fn[K] LiveState::active(self : LiveState[K]) -> AudioPatch[K] {
  match self {
    Steady(active) | Switching(active~, ..) => active
  }
}

///|
/// Crossfading live audio patch runtime.
/// Supports block-boundary hot swaps (`swap`) with zero-allocation audio
/// rendering and control updates.
pub struct LivePatch[K] {
  priv raw : @staging.DspHotSwap
  priv mut state : LiveState[K]
  priv rejection : Rejection[K]
  priv context : DspContext
}

///|
/// Create a `LivePatch[K]` from a `Patch[K]` blueprint, supporting
/// crossfading hot swaps (`swap(...)`).
pub fn[K] LivePatch::LivePatch(
  patch : Patch[K],
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
  channels? : Channels,
) -> LivePatch[K] raise LivePatchError {
  let active = AudioPatch(patch, context, channels?) catch {
    error => raise Compile(error)
  }
  let raw = @staging.DspHotSwap::from_graph(active.raw, crossfade_samples~) catch {
    NegativeCrossfade(samples) => raise NegativeCrossfade(samples)
  }
  { raw, state: Steady(active), rejection: Rejection(active.slots), context, }
}

///|
/// Promote the pending patch once the swap to it has finished.
fn[K] LivePatch::settle(self : LivePatch[K]) -> Unit {
  if self.state is Switching(pending~, ..) && !self.raw.is_switching() {
    self.state = Steady(pending)
  }
}

///|
/// The channel count of every patch it plays.
pub fn[K] LivePatch::channels(self : LivePatch[K]) -> Channels {
  self.state.active().channels()
}

///|
/// The numeric control handle of `key` in the initial patch, or `None` when
/// unbound or a gate key.
pub fn[K : Eq] LivePatch::control(
  self : LivePatch[K],
  key : K,
) -> ParamHandle[K]? {
  self.state.active().slots.param_handle(key)
}

///|
/// The gate control handle of `key` in the initial patch, or `None` when
/// unbound or not a gate key.
pub fn[K : Eq] LivePatch::gate_control(
  self : LivePatch[K],
  key : K,
) -> GateHandle[K]? {
  self.state.active().slots.gate_handle(key)
}

///|
/// Compile and queue a replacement `Patch[K]` for the next `process(...)`
/// block boundary, crossfading from the active patch while preserving
/// live-editability.
pub fn[K : Eq] LivePatch::swap(
  self : LivePatch[K],
  next : Patch[K],
) -> Unit raise LivePatchSwapError {
  self.settle()
  guard self.state is Steady(active) else { raise PendingSwap }
  let compiled = AudioPatch(next, self.context, channels=self.channels()) catch {
    error => raise RecompileRejected(error)
  }
  try! self.raw.queue_swap(compiled.raw)
  self.state = Switching(active~, pending=compiled.rekeyed(active.slots.keys))
}

///|
/// Process one full block of the compiled buffer capacity into `left` and
/// `right`, crossfading between active and pending patches when a swap is in
/// flight. Allocates nothing.
pub fn[K] LivePatch::process(self : LivePatch[K]) -> Unit {
  self.raw.process()
}

///|
/// Process `frames` samples into `left` and `right`, returning `true` when
/// `0 < frames <= capacity`, or `false` (clearing output to silence) when
/// `frames` is out of range. Allocates nothing.
pub fn[K] LivePatch::process_frames(
  self : LivePatch[K],
  frames : Int32,
) -> Bool {
  self.raw.process_frames(frames)
}

///|
/// The output's channel 0 as the last `process` rendered it: the same
/// buffer across swaps and edits.
pub fn[K] LivePatch::left(self : LivePatch[K]) -> ArrayView[Float] {
  self.raw.left().as_view()
}

///|
/// The output's channel 1 as the last `process` rendered it; for a mono
/// output, the buffer `left` gives.
pub fn[K] LivePatch::right(self : LivePatch[K]) -> ArrayView[Float] {
  self.raw.right().as_view()
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// `process()` call.
pub fn[K] LivePatch::last_sanitized_count(self : LivePatch[K]) -> Int32 {
  self.raw.last_sanitized_count()
}

///|
/// Set every numeric target of `handle` in the active and any pending patch,
/// recording it for future live edits. Allocates nothing.
pub fn[K] LivePatch::set_handle(
  self : LivePatch[K],
  handle : ParamHandle[K],
  value : Double,
) -> ControlStatus {
  self.settle()
  let rejection = self.rejection
  match self.state {
    Steady(active) => {
      let status = active.slots.check_param(
        active.raw,
        handle.index,
        value,
        rejection,
      )
      if !(status is Applied) {
        return status
      }
      active.slots.apply_param(active.raw, active.cells, handle.index, value)
    }
    Switching(active~, pending~) => {
      let status = active.slots.check_param(
        active.raw,
        handle.index,
        value,
        rejection,
      )
      if !(status is Applied) {
        return status
      }
      let pending_status = pending.slots.check_param(
        pending.raw,
        handle.index,
        value,
        rejection,
      )
      if !(pending_status is Applied) {
        return pending_status
      }
      active.slots.apply_param(active.raw, active.cells, handle.index, value)
      pending.slots.apply_param(pending.raw, pending.cells, handle.index, value)
    }
  }
  Applied
}

///|
/// Set every gate target of `handle` in the active and any pending patch.
/// Allocates nothing.
pub fn[K] LivePatch::set_gate_handle(
  self : LivePatch[K],
  handle : GateHandle[K],
  open : Bool,
) -> ControlStatus {
  self.settle()
  let rejection = self.rejection
  match self.state {
    Steady(active) => {
      let status = active.slots.check_gate(handle.index, open, rejection)
      if !(status is Applied) {
        return status
      }
      active.slots.apply_gate(active.raw, handle.index, open)
    }
    Switching(active~, pending~) => {
      let status = active.slots.check_gate(handle.index, open, rejection)
      if !(status is Applied) {
        return status
      }
      let pending_status = pending.slots.check_gate(
        handle.index,
        open,
        rejection,
      )
      if !(pending_status is Applied) {
        return pending_status
      }
      active.slots.apply_gate(active.raw, handle.index, open)
      pending.slots.apply_gate(pending.raw, handle.index, open)
    }
  }
  Applied
}

///|
/// Resolve numeric `key` and set `value` in the active and any pending patch.
/// Allocates nothing.
pub fn[K : Eq] LivePatch::set(
  self : LivePatch[K],
  key : K,
  value : Double,
) -> ControlStatus {
  let active = self.state.active()
  guard active.slots.param_handle(key) is Some(handle) else {
    return self.rejection.unbound_key(active.slots, key)
  }
  self.set_handle(handle, value)
}

///|
/// Resolve gate `key` and set `open` in the active and any pending patch.
/// Allocates nothing.
pub fn[K : Eq] LivePatch::set_gate(
  self : LivePatch[K],
  key : K,
  open : Bool,
) -> ControlStatus {
  let active = self.state.active()
  guard active.slots.gate_handle(key) is Some(handle) else {
    return self.rejection.unbound_key(active.slots, key)
  }
  self.set_gate_handle(handle, open)
}

///|
/// Check the whole `update` against the active and any pending patch, then
/// apply it in order in both and record it for future live edits. Allocates
/// nothing.
pub fn[K] LivePatch::apply(
  self : LivePatch[K],
  update : ControlUpdate[K],
) -> ControlStatus {
  self.settle()
  let rejection = self.rejection
  match self.state {
    Steady(active) => {
      let status = active.slots.check_update(active.raw, update, rejection)
      if !(status is Applied) {
        return status
      }
      active.slots.apply_update(active.raw, active.cells, update)
    }
    Switching(active~, pending~) => {
      let status = active.slots.check_update(active.raw, update, rejection)
      if !(status is Applied) {
        return status
      }
      let pending_status = pending.slots.check_update(
        pending.raw,
        update,
        rejection,
      )
      if !(pending_status is Applied) {
        return pending_status
      }
      active.slots.apply_update(active.raw, active.cells, update)
      pending.slots.apply_update(pending.raw, pending.cells, update)
    }
  }
  Applied
}

///|
/// What the last control this `LivePatch` rejected was, from whichever patch
/// refused it; see `AudioPatch::last_rejection`.
pub fn[K] LivePatch::last_rejection(self : LivePatch[K]) -> PatchRejection[K]? {
  self.rejection.details()
}
