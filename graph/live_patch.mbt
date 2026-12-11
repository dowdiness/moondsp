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
/// Why a live swap or topology edit batch cannot be queued on a `LivePatch`.
#derive(Debug)
pub(all) suberror LivePatchEditError {
  PendingSwap
  /// The edited patch or its bindings failed validation.
  InvalidPatch(PatchError)
  /// The replacement or edited patch does not compile.
  RecompileRejected(PatchCompileError)
}

///|
pub extend LivePatchEditError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for LivePatchEditError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend LivePatchEditError with Show::{to_string, output}

///|
/// The value each slot last set since the document was last edited, and
/// the order the slots were last set in. Its arrays are sized by the slot
/// count when it is made; recording allocates nothing.
priv struct WrittenControls {
  values : FixedArray[Double]
  written : FixedArray[Bool]
  /// The written slots, the least recently set first.
  order : FixedArray[Int32]
  mut count : Int32
}

///|
fn WrittenControls::WrittenControls(slot_count : Int32) -> WrittenControls {
  {
    values: FixedArray::make(slot_count, 0.0),
    written: FixedArray::make(slot_count, false),
    order: FixedArray::make(slot_count, 0),
    count: 0,
  }
}

///|
/// Record that `slot` set `value`. Allocates nothing.
fn WrittenControls::record(
  self : WrittenControls,
  slot : Int32,
  value : Double,
) -> Unit {
  if self.written[slot] {
    let mut at = 0
    while self.order[at] != slot {
      at += 1
    }
    for index in at..<(self.count - 1) {
      self.order[index] = self.order[index + 1]
    }
    self.order[self.count - 1] = slot
  } else {
    self.written[slot] = true
    self.order[self.count] = slot
    self.count += 1
  }
  self.values[slot] = value
}

///|
/// Record each numeric write of `update`, in order. Allocates nothing.
fn[K] WrittenControls::record_update(
  self : WrittenControls,
  update : ControlUpdate[K],
) -> Unit {
  for index in 0..<update.raw.length() {
    if !update.raw.is_gate(index) {
      self.record(update.raw.slot(index), update.raw.value(index))
    }
  }
}

///|
/// Each recorded value as a `(name, param, value)` of the parameters
/// `slots` targets, the least recently set first.
fn[K] WrittenControls::fold(
  self : WrittenControls,
  slots : SlotTable[K],
) -> Array[(String, NodeParam, Double)] {
  let params : Array[(String, NodeParam, Double)] = []
  for index in 0..<self.count {
    let slot = self.order[index]
    guard slots.row(slot) is Some(targets) else { continue }
    for target in 0..<targets.length() {
      if targets[target] is Param(target, unit~, scale~) {
        params.push(
          (
            target.raw.name,
            target.raw.param,
            unit.convert(self.values[slot]) * scale,
          ),
        )
      }
    }
  }
  params
}

///|
fn WrittenControls::clear(self : WrittenControls) -> Unit {
  for index in 0..<self.count {
    self.written[self.order[index]] = false
  }
  self.count = 0
}

///|
fn[K : Eq] edited_template(
  document : GraphDocument,
  params : Array[(String, NodeParam, Double)],
  edits : Array[PatchEdit],
  bindings : Array[Binding[K]],
) -> (GraphDocument, BoundTemplate[K]) raise LivePatchEditError {
  let edited = document.apply(params, edits) catch {
    error => raise InvalidPatch(error)
  }
  let template = BoundTemplate::of(AnalyzedGraph::analyze(edited), bindings) catch {
    error => raise InvalidPatch(error)
  }
  (edited, template)
}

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
/// Live-editable, crossfading audio patch runtime (ADR-0043).
/// Unifies block-boundary hot swaps (`swap`) and live transactional topology
/// edits (`edit`) with zero-allocation audio rendering and control updates.
pub struct LivePatch[K] {
  priv raw : @staging.DspHotSwap
  priv mut state : LiveState[K]
  priv rejection : Rejection[K]
  priv mut bindings : Array[Binding[K]]
  priv context : DspContext
  priv mut document : GraphDocument?
  priv written : WrittenControls
}

///|
/// Create a `LivePatch[K]` from an editable `Patch[K]` blueprint, supporting
/// both live topology `edit(...)` and full crossfade `swap(...)`.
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
  let bindings = extract_raw_bindings(patch.template.bindings())
  {
    raw,
    state: Steady(active),
    rejection: Rejection(active.slots),
    bindings,
    context,
    document: patch.document,
    written: WrittenControls(active.slots.keys.length()),
  }
}

///|
/// Promote the pending patch once the swap to it has finished.
fn[K] LivePatch::settle(self : LivePatch[K]) -> Unit {
  if self.state is Switching(pending~, ..) && !self.raw.is_switching() {
    self.state = Steady(pending)
  }
}

///|
/// The patch playing once any swap in flight finishes.
fn[K] LivePatch::newest(self : LivePatch[K]) -> AudioPatch[K] {
  self.settle()
  match self.state {
    Steady(active) => active
    Switching(pending~, ..) => pending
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
) -> Unit raise LivePatchEditError {
  self.settle()
  guard self.state is Steady(active) else { raise PendingSwap }
  let compiled = AudioPatch(next, self.context, channels=self.channels()) catch {
    error => raise RecompileRejected(error)
  }
  try! self.raw.queue_swap(compiled.raw)
  self.state = Switching(active~, pending=compiled.rekeyed(active.slots.keys))
  self.document = next.document
  self.bindings = extract_raw_bindings(next.template.bindings())
  self.written.clear()
}

///|
/// Queue a single topology edit for the next block boundary.
pub fn[K : Eq] LivePatch::edit_one(
  self : LivePatch[K],
  edit : PatchEdit,
) -> Unit raise LivePatchEditError {
  self.edit([edit])
}

///|
/// Queue an ordered topology-edit batch for the next block boundary. The
/// batch is transactional: an edit that cannot apply, a binding that no
/// longer validates, or a recompilation failure raises and leaves the
/// current patch unchanged.
pub fn[K : Eq] LivePatch::edit(
  self : LivePatch[K],
  edits : Array[PatchEdit],
) -> Unit raise LivePatchEditError {
  let params = self.written.fold(self.newest().slots)
  guard self.document is Some(doc) else {
    raise InvalidPatch(InvalidNodeId("Patch::build patches use swap"))
  }
  let (edited, template) = edited_template(doc, params, edits, self.bindings)
  self.settle()
  guard self.state is Steady(active) else { raise PendingSwap }
  let next = AudioPatch::compile(
    template,
    self.context,
    channels=self.channels(),
  ) catch {
    error => raise RecompileRejected(error)
  }
  next.raw.copy_compatible_runtime_state_from(active.raw)
  try! self.raw.queue_swap(next.raw)
  self.state = Switching(active~, pending=next.rekeyed(active.slots.keys))
  self.document = Some(edited)
  self.written.clear()
}

///|
/// Process `frames` samples (defaulting to the compiled buffer capacity) into
/// the buffers `left` and `right` give, crossfading between active and pending
/// patches when a swap or edit is in flight. Allocates nothing.
pub fn[K] LivePatch::process(self : LivePatch[K], frames? : Int32) -> Unit {
  self.raw.process(frames?)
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
  self.written.record(handle.index, value)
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
  self.written.record_update(update)
  Applied
}

///|
/// What the last control this `LivePatch` rejected was, from whichever patch
/// refused it; see `AudioPatch::last_rejection`.
pub fn[K] LivePatch::last_rejection(self : LivePatch[K]) -> PatchRejection[K]? {
  self.rejection.details()
}
