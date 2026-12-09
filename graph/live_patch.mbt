///|
/// Why a `LivePatch` cannot be created.
#derive(Debug)
pub(all) suberror LivePatchError {
  /// A binding does not validate against the document.
  Bindings(ControlBindingError)
  /// The patch's graph does not compile.
  Compile(PatchCompileError)
  /// The crossfade staging wrapper could not be created (e.g. negative crossfade).
  HotSwap(HotSwapError)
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
/// Why a live topology edit batch cannot be queued on a `LivePatch`.
#derive(Debug)
pub(all) suberror LivePatchEditError {
  /// This `LivePatch` was created from raw `AudioPatch` without an editable blueprint.
  NoEditableBlueprint
  PendingSwap
  InvalidEdit(GraphDocumentError)
  /// A binding no longer validates against the edited document.
  InvalidBindings(ControlBindingError)
  /// The edited document's graph does not compile.
  RecompileRejected(PatchCompileError)
  HotSwap(HotSwapQueueError)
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
/// Record each write of `update`, in order. Allocates nothing.
fn[K] WrittenControls::record_update(
  self : WrittenControls,
  update : ControlUpdate[K],
) -> Unit {
  for index in 0..<update.raw.length() {
    self.record(update.raw.slot(index), update.raw.value(index))
  }
}

///|
/// Each recorded value as a `(name, param, value)` of the parameters
/// `slots` targets, the least recently set first.
fn[K] WrittenControls::fold(
  self : WrittenControls,
  slots : SlotTable[K],
) -> Array[(String, GraphParam, Double)] {
  let params : Array[(String, GraphParam, Double)] = []
  for index in 0..<self.count {
    let slot = self.order[index]
    guard slots.row(slot) is Some(targets) else { continue }
    for target in 0..<targets.length() {
      if targets[target] is Graph(target, unit~, scale~) {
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
  params : Array[(String, GraphParam, Double)],
  edits : Array[PatchEdit],
  bindings : Array[ControlBinding[K]],
) -> (GraphDocument, BoundTemplate[K]) raise LivePatchEditError {
  let edited = document.apply(params, edits) catch {
    error => raise InvalidEdit(error)
  }
  let template = BoundTemplate::of(AnalyzedGraph::analyze(edited), bindings) catch {
    error => raise InvalidBindings(error)
  }
  (edited, template)
}

///|
priv struct LiveEditState[K] {
  bindings : Array[ControlBinding[K]]
  context : DspContext
  mut document : GraphDocument
  written : WrittenControls
}

///|
/// Live-editable, crossfading audio patch runtime (ADR-0043).
/// Unifies block-boundary hot swaps (`swap`) and live transactional topology
/// edits (`edit`) with zero-allocation audio rendering and control updates.
pub struct LivePatch[K] {
  priv raw : @staging.DspHotSwap
  priv mut active : AudioPatch[K]
  priv mut pending : AudioPatch[K]?
  priv rejection : Rejection[K]
  priv mut editing : LiveEditState[K]?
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
  let active = AudioPatch::compile(patch.template, context, channels?) catch {
    error => raise Compile(error)
  }
  let raw = @staging.DspHotSwap::from_graph(active.raw, crossfade_samples~) catch {
    error => raise HotSwap(error)
  }
  let bindings = extract_raw_bindings(patch.template.bindings())
  {
    raw,
    active,
    pending: None,
    rejection: Rejection(active.slots),
    editing: Some({
      bindings,
      context,
      document: patch.document,
      written: WrittenControls(active.slots.keys.length()),
    }),
  }
}

///|
/// Create a `LivePatch[K]` wrapping an already-compiled `AudioPatch[K]` for
/// block-boundary crossfade `swap(...)`.
pub fn[K] LivePatch::from_audio(
  active : AudioPatch[K],
  crossfade_samples~ : Int32 = 0,
) -> LivePatch[K] raise HotSwapError {
  {
    raw: @staging.DspHotSwap::from_graph(active.raw, crossfade_samples~),
    active,
    pending: None,
    rejection: Rejection(active.slots),
    editing: None,
  }
}

///|
/// Create a `LivePatch[K]` from a `GraphDocument` and `bindings`.
pub fn[K : Eq] LivePatch::from_document(
  document : GraphDocument,
  bindings : Array[ControlBinding[K]],
  context : DspContext,
  crossfade_samples~ : Int32 = 0,
  channels? : Channels,
) -> LivePatch[K] raise LivePatchError {
  let template = BoundTemplate::of(AnalyzedGraph::analyze(document), bindings) catch {
    error => raise Bindings(error)
  }
  let active = AudioPatch::compile(template, context, channels?) catch {
    error => raise Compile(error)
  }
  let raw = @staging.DspHotSwap::from_graph(active.raw, crossfade_samples~) catch {
    error => raise HotSwap(error)
  }
  {
    raw,
    active,
    pending: None,
    rejection: Rejection(active.slots),
    editing: Some({
      bindings: bindings.copy(),
      context,
      document,
      written: WrittenControls(active.slots.keys.length()),
    }),
  }
}

///|
/// Promote the pending patch once the swap to it has finished.
fn[K] LivePatch::settle(self : LivePatch[K]) -> Unit {
  if self.pending is Some(next) && !self.raw.is_switching() {
    self.active = next
    self.pending = None
  }
}

///|
/// The patch playing once any swap in flight finishes.
fn[K] LivePatch::newest(self : LivePatch[K]) -> AudioPatch[K] {
  self.settle()
  match self.pending {
    Some(next) => next
    None => self.active
  }
}

///|
/// The channel count of every patch it plays.
pub fn[K] LivePatch::channels(self : LivePatch[K]) -> Channels {
  self.active.channels()
}

///|
/// The slot of `key` in the initial template, or `None` when not bound.
pub fn[K : Eq] LivePatch::slot(self : LivePatch[K], key : K) -> ControlSlot? {
  self.active.slots.slot(key)
}

///|
/// Queue a compiled replacement `AudioPatch[K]` for the next `process(...)`
/// block boundary, crossfading from the active patch.
pub fn[K : Eq] LivePatch::swap(
  self : LivePatch[K],
  next : AudioPatch[K],
) -> Unit raise HotSwapQueueError {
  self.settle()
  self.raw.queue_swap(next.raw)
  self.pending = Some(next.rekeyed(self.active.slots.keys))
  self.editing = None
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
  guard self.editing is Some(state) else { raise NoEditableBlueprint }
  let params = state.written.fold(self.newest().slots)
  let (edited, template) = edited_template(
    state.document,
    params,
    edits,
    state.bindings,
  )
  self.settle()
  guard self.pending is None else { raise PendingSwap }
  let next = AudioPatch::compile(
    template,
    state.context,
    channels=self.channels(),
  ) catch {
    error => raise RecompileRejected(error)
  }
  next.raw.copy_compatible_runtime_state_from(self.active.raw)
  self.raw.queue_swap(next.raw) catch {
    error => raise HotSwap(error)
  }
  self.pending = Some(next.rekeyed(self.active.slots.keys))
  state.document = edited
  state.written.clear()
}

///|
/// Process one block of the context's block size into the buffers `left`
/// and `right` give, crossfading between active and pending patches when a
/// swap or edit is in flight. Allocates nothing.
pub fn[K] LivePatch::process(self : LivePatch[K], context : DspContext) -> Unit {
  self.raw.process(context)
}

///|
/// The output's channel 0 as the last `process` rendered it: the same
/// buffer across swaps and edits.
pub fn[K] LivePatch::left(self : LivePatch[K]) -> BufferView {
  self.raw.left().view()
}

///|
/// The output's channel 1 as the last `process` rendered it; for a mono
/// output, the buffer `left` gives.
pub fn[K] LivePatch::right(self : LivePatch[K]) -> BufferView {
  self.raw.right().view()
}

///|
/// Number of non-finite samples replaced with 0.0 during the most recent
/// `process()` call.
pub fn[K] LivePatch::last_sanitized_count(self : LivePatch[K]) -> Int32 {
  self.raw.last_sanitized_count()
}

///|
/// Set every target of `slot` in the active and any pending patch, recording
/// it for future live edits. Allocates nothing.
pub fn[K] LivePatch::set_slot(
  self : LivePatch[K],
  slot : ControlSlot,
  value : Double,
) -> ControlStatus {
  self.settle()
  let active = self.active
  let rejection = self.rejection
  let status = active.slots.check(active.raw, slot, value, rejection)
  if !(status is Applied) {
    return status
  }
  if self.pending is Some(next) {
    let pending_status = next.slots.check(next.raw, slot, value, rejection)
    if !(pending_status is Applied) {
      return pending_status
    }
  }
  active.slots.apply(active.raw, active.cells, slot, value)
  if self.pending is Some(next) {
    next.slots.apply(next.raw, next.cells, slot, value)
  }
  if self.editing is Some(state) {
    state.written.record(slot.index, value)
  }
  Applied
}

///|
/// Resolve `key` and set `value` in the active and any pending patch.
/// Allocates nothing.
pub fn[K : Eq] LivePatch::set(
  self : LivePatch[K],
  key : K,
  value : Double,
) -> ControlStatus {
  guard self.active.slots.index_of(key) is Some(index) else {
    return self.rejection.unbound_key(self.active.slots, key)
  }
  self.set_slot({ index, }, value)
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
  let active = self.active
  let rejection = self.rejection
  let status = active.slots.check_update(active.raw, update, rejection)
  if !(status is Applied) {
    return status
  }
  if self.pending is Some(next) {
    let pending_status = next.slots.check_update(next.raw, update, rejection)
    if !(pending_status is Applied) {
      return pending_status
    }
  }
  active.slots.apply_update(active.raw, active.cells, update)
  if self.pending is Some(next) {
    next.slots.apply_update(next.raw, next.cells, update)
  }
  if self.editing is Some(state) {
    state.written.record_update(update)
  }
  Applied
}

///|
/// What the last control this `LivePatch` rejected was, from whichever patch
/// refused it; see `AudioPatch::last_rejection`.
pub fn[K] LivePatch::last_rejection(self : LivePatch[K]) -> PatchRejection[K]? {
  self.rejection.details()
}
