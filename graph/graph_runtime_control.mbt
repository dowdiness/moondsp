///|
/// Flat, field-less status returned by zero-allocation control updates.
/// Detailed off-thread diagnostics remain available via `last_rejection()`.
#derive(Debug, Eq)
pub(all) enum ControlStatus {
  Applied
  /// The key is not bound, or the slot names a key the patch does not bind.
  UnknownKey
  /// A slot no key of the patch's template has.
  UnknownHandle
  /// A parameter's domain does not hold the converted value.
  InvalidParamValue
  /// A gate takes only 0 or 1.
  InvalidGateValue
  /// A host value cell rejected an out-of-range or non-finite value.
  InvalidValue
  /// The update took more writes than its capacity since its last `clear`.
  CapacityExceeded
}

///|
pub extend ControlStatus with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlStatus with Eq::{not_equal, equal}

///|
pub impl Show for ControlStatus with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend ControlStatus with Show::{to_string, output}

///|
/// True when the control update was applied without rejection.
pub fn ControlStatus::is_applied(self : ControlStatus) -> Bool {
  self is Applied
}

///|
/// What a patch owner's last rejected control was: its `last_rejection`, one
/// case for each non-`Applied` `ControlStatus`.
#derive(Debug, Eq)
pub(all) enum PatchRejection[K] {
  UnknownKey(K, entry~ : Int32?)
  UnknownHandle(ControlHandle, entry~ : Int32?)
  /// The key, the node and parameter of its target, and the converted value
  /// outside the parameter's domain.
  InvalidParamValue(K, String, NodeParam, Double, entry~ : Int32?)
  /// The key binds a gate, which takes only 0 or 1.
  InvalidGateValue(K, Double, entry~ : Int32?)
  InvalidValue(K, String, Double, entry~ : Int32?)
  CapacityExceeded
}

///|
pub extend PatchRejection with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend PatchRejection with Eq::{not_equal, equal}

///|
pub impl[K : Debug] Show for PatchRejection[K] with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend PatchRejection with Show::{to_string, output}

///|
/// Where a patch owner records its last rejected control. It is made with
/// the owner, and a rejection overwrites it in place, allocating nothing: the
/// slots and key it keeps are references to existing values.
priv struct Rejection[K] {
  mut status : ControlStatus
  /// The slots whose table refused the control.
  mut slots : SlotTable[K]
  /// The refused write's slot; `None` for an overflowed update or an unbound
  /// key.
  mut slot : Int32?
  /// The index, in the slot's row, of the target that refused the value;
  /// `None` when no target did.
  mut target : Int32?
  /// The refused value.
  mut value : Double
  /// The index of the refused write in its update; `None` for a single write
  /// or an overflowed update.
  mut entry : Int32?
  /// The unbound key `set` took, or empty. Its capacity of one holds it
  /// without growing.
  unbound : Array[K]
}

///|
fn[K] Rejection::Rejection(slots : SlotTable[K]) -> Rejection[K] {
  {
    status: Applied,
    slots,
    slot: None,
    target: None,
    value: 0.0,
    entry: None,
    unbound: Array(capacity=1),
  }
}

///|
/// Record that `slots` refused `value` at target `target` of slot `slot`, no
/// target meaning the slot names no row, and return the status.
fn[K] Rejection::refuse(
  self : Rejection[K],
  slots : SlotTable[K],
  slot : Int32,
  target : Int32?,
  value : Double,
) -> ControlStatus {
  let status : ControlStatus = match target {
    None =>
      if slot >= 0 && slot < slots.keys.length() {
        UnknownKey
      } else {
        UnknownHandle
      }
    Some(target) =>
      match slots.rows[slot].unwrap()[target] {
        Param(_, ..) => InvalidParamValue
        Gate(_) => InvalidGateValue
        Value(_, ..) => InvalidValue
      }
  }
  self.record(slots, Some(slot), target, value, status)
}

///|
/// Record that an update overflowed. Allocates nothing.
fn[K] Rejection::overflow(
  self : Rejection[K],
  slots : SlotTable[K],
) -> ControlStatus {
  self.record(slots, None, None, 0.0, CapacityExceeded)
}

///|
fn[K] Rejection::record(
  self : Rejection[K],
  slots : SlotTable[K],
  slot : Int32?,
  target : Int32?,
  value : Double,
  status : ControlStatus,
) -> ControlStatus {
  self.slots = slots
  self.slot = slot
  self.target = target
  self.value = value
  self.entry = None
  self.unbound.clear()
  self.status = status
  status
}

///|
/// Record that `slots` do not bind `key`. Allocates nothing.
fn[K] Rejection::unbound_key(
  self : Rejection[K],
  slots : SlotTable[K],
  key : K,
) -> ControlStatus {
  ignore(self.record(slots, None, None, 0.0, UnknownKey))
  self.unbound.push(key)
  UnknownKey
}

///|
/// The last recorded rejection, or `None` before the first. Allocates.
fn[K] Rejection::details(self : Rejection[K]) -> PatchRejection[K]? {
  if self.status is Applied {
    return None
  }
  let keys = self.slots.keys
  let value = self.value
  let entry = self.entry
  let details : PatchRejection[K] = match (self.status, self.slot) {
    (Applied, _) => abort("unreachable")
    (CapacityExceeded, _) => CapacityExceeded
    (UnknownKey, None) => UnknownKey(self.unbound[0], entry~)
    (UnknownKey, Some(slot)) => UnknownKey(keys[slot], entry~)
    (UnknownHandle, slot) => UnknownHandle({ index: slot.unwrap(), }, entry~)
    (InvalidParamValue | InvalidGateValue | InvalidValue, slot) => {
      let slot = slot.unwrap()
      match self.slots.rows[slot].unwrap()[self.target.unwrap()] {
        Param(target, unit~, scale~) =>
          InvalidParamValue(
            keys[slot],
            target.node(),
            target.param(),
            unit.convert(value) * scale,
            entry~,
          )
        Gate(_) => InvalidGateValue(keys[slot], value, entry~)
        Value(_, name~, ..) => InvalidValue(keys[slot], name, value, entry~)
      }
    }
  }
  Some(details)
}

///|
/// Why a `ControlUpdate` cannot be made.
#derive(Debug, Eq)
pub(all) suberror ControlUpdateError {
  NegativeCapacity(Int32)
}

///|
pub extend ControlUpdateError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlUpdateError with Eq::{not_equal, equal}

///|
pub impl Show for ControlUpdateError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend ControlUpdateError with Show::{to_string, output}

///|
/// Staged (slot, value) writes, checked whole and then applied in order by a
/// patch owner's `apply`. Its capacity is fixed when it is made, off the
/// audio thread; staging into it allocates nothing.
#warnings("-unused_type_variable")
pub struct ControlUpdate[K] {
  priv raw : @runtime.ControlBatch
}

///|
/// An empty control update taking up to `capacity` writes.
pub fn[K] ControlUpdate::ControlUpdate(
  capacity~ : Int32,
) -> ControlUpdate[K] raise ControlUpdateError {
  guard @runtime.ControlBatch::with_capacity(capacity) is Some(raw) else {
    raise NegativeCapacity(capacity)
  }
  { raw, }
}

///|
/// Empty the update, and lift the poison of an overflow.
pub fn[K] ControlUpdate::clear(self : ControlUpdate[K]) -> Unit {
  self.raw.clear()
}

///|
/// Stage `value` for `slot`. Writing past the capacity poisons the update
/// until `clear`: `apply` then reports `CapacityExceeded`.
pub fn[K] ControlUpdate::set(
  self : ControlUpdate[K],
  slot : ControlHandle,
  value : Double,
) -> Unit {
  ignore(self.raw.push(slot.index, value))
}

///|
/// Stage a gate-on event (`1.0`) for an ADSR gate `slot`.
pub fn[K] ControlUpdate::gate_on(
  self : ControlUpdate[K],
  slot : ControlHandle,
) -> Unit {
  ignore(self.raw.push(slot.index, 1.0))
}

///|
/// Stage a gate-off event (`0.0`) for an ADSR gate `slot`.
pub fn[K] ControlUpdate::gate_off(
  self : ControlUpdate[K],
  slot : ControlHandle,
) -> Unit {
  ignore(self.raw.push(slot.index, 0.0))
}

///|
/// Number of staged writes.
pub fn[K] ControlUpdate::length(self : ControlUpdate[K]) -> Int32 {
  self.raw.length()
}

///|
/// The handle of the `index`-th staged write, which is below `length()`.
pub fn[K] ControlUpdate::handle(
  self : ControlUpdate[K],
  index : Int32,
) -> ControlHandle {
  { index: self.raw.slot(index), }
}

///|
/// The value of the `index`-th staged write, which is below `length()`.
pub fn[K] ControlUpdate::value(
  self : ControlUpdate[K],
  index : Int32,
) -> Double {
  self.raw.value(index)
}

///|
/// Why `graph` refuses `value` for `slot`, recorded in `rejection`, or
/// `Applied`. Allocates nothing.
fn[K] SlotTable::check(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  slot : ControlHandle,
  value : Double,
  rejection : Rejection[K],
) -> ControlStatus {
  guard self.row(slot.index) is Some(row) else {
    return rejection.refuse(self, slot.index, None, value)
  }
  for target in 0..<row.length() {
    if !row[target].accepts(graph, value) {
      return rejection.refuse(self, slot.index, Some(target), value)
    }
  }
  Applied
}

///|
/// Set `value` on every target of `slot` in `graph` and its `cells`, which
/// `check` took.
fn[K] SlotTable::apply(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  cells : FixedArray[Double],
  slot : ControlHandle,
  value : Double,
) -> Unit {
  guard self.rows[slot.index] is Some(row) else { return }
  for target in 0..<row.length() {
    row[target].apply(graph, cells, value)
  }
}

///|
/// Check `value` for `slot`, then set it.
fn[K] SlotTable::write(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  cells : FixedArray[Double],
  slot : ControlHandle,
  value : Double,
  rejection : Rejection[K],
) -> ControlStatus {
  let status = self.check(graph, slot, value, rejection)
  if !(status is Applied) {
    return status
  }
  self.apply(graph, cells, slot, value)
  Applied
}

///|
/// Why `graph` refuses `update`, recorded in `rejection` with the index of
/// the refused write, or `Applied`.
fn[K] SlotTable::check_update(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  update : ControlUpdate[K],
  rejection : Rejection[K],
) -> ControlStatus {
  guard !update.raw.overflowed() else { return rejection.overflow(self) }
  for index in 0..<update.raw.length() {
    let status = self.check(
      graph,
      update.handle(index),
      update.raw.value(index),
      rejection,
    )
    if !(status is Applied) {
      rejection.entry = Some(index)
      return status
    }
  }
  Applied
}

///|
/// Set `update` in order, which `check_update` took.
fn[K] SlotTable::apply_update(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  cells : FixedArray[Double],
  update : ControlUpdate[K],
) -> Unit {
  for index in 0..<update.raw.length() {
    self.apply(graph, cells, update.handle(index), update.raw.value(index))
  }
}

///|
/// Check the whole update, then set it in order.
fn[K] SlotTable::update(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  cells : FixedArray[Double],
  update : ControlUpdate[K],
  rejection : Rejection[K],
) -> ControlStatus {
  let status = self.check_update(graph, update, rejection)
  if !(status is Applied) {
    return status
  }
  self.apply_update(graph, cells, update)
  Applied
}

///|
/// Resolve `key` and write it to `graph`.
fn[K : Eq] SlotTable::set(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  cells : FixedArray[Double],
  key : K,
  value : Double,
  rejection : Rejection[K],
) -> ControlStatus {
  guard self.index_of(key) is Some(index) else {
    return rejection.unbound_key(self, key)
  }
  self.write(graph, cells, { index, }, value, rejection)
}

///|
/// The control handle of `key` in this patch's template, or `None` when it
/// does not bind `key`.
pub fn[K : Eq] AudioPatch::control(
  self : AudioPatch[K],
  key : K,
) -> ControlHandle? {
  self.slots.slot(key)
}

///|
/// Set every target of `handle` to `value`. Allocates nothing.
pub fn[K] AudioPatch::set_handle(
  self : AudioPatch[K],
  handle : ControlHandle,
  value : Double,
) -> ControlStatus {
  self.slots.write(self.raw, self.cells, handle, value, self.rejection)
}

///|
/// Resolve `key` and write `value` to it. Allocates nothing.
pub fn[K : Eq] AudioPatch::set(
  self : AudioPatch[K],
  key : K,
  value : Double,
) -> ControlStatus {
  self.slots.set(self.raw, self.cells, key, value, self.rejection)
}

///|
/// Check the whole update, then set it in order, or report the first rejected
/// write and change nothing. `Applied` when applied. Allocates nothing.
pub fn[K] AudioPatch::apply(
  self : AudioPatch[K],
  update : ControlUpdate[K],
) -> ControlStatus {
  self.slots.update(self.raw, self.cells, update, self.rejection)
}

///|
/// What `apply(update)` would report, changing nothing in the patch; a
/// rejection is recorded for `last_rejection`. Allocates nothing.
pub fn[K] AudioPatch::check(
  self : AudioPatch[K],
  update : ControlUpdate[K],
) -> ControlStatus {
  self.slots.check_update(self.raw, update, self.rejection)
}

///|
/// Atomically validate `update`, reset runtime state, and apply `update`.
/// Allocates nothing.
pub fn[K] AudioPatch::restart(
  self : AudioPatch[K],
  update : ControlUpdate[K],
) -> ControlStatus {
  let graph = self.raw
  let status = self.slots.check_update(graph, update, self.rejection)
  if !(status is Applied) {
    return status
  }
  self.reset()
  self.slots.apply_update(graph, self.cells, update)
  Applied
}

///|
/// The value of `cell`, a cell of the template this patch was compiled
/// from. Allocates nothing.
pub fn[K] AudioPatch::value(self : AudioPatch[K], cell : ValueRef) -> Double {
  self.cells[cell.index]
}

///|
/// The index, in its update, of the write the last refused `apply`, `check`
/// or `restart` refused; `None` for an overflowed update or a refused single
/// write. Meaningful only right after such a refusal. Allocates nothing, so
/// an audio thread may read it.
pub fn[K] AudioPatch::refused_entry(self : AudioPatch[K]) -> Int32? {
  self.rejection.entry
}

///|
/// What the last control this patch rejected was, by key, target and value;
/// `None` before the first rejection. Later successful controls leave it.
/// Allocates, so read it off the audio thread.
pub fn[K] AudioPatch::last_rejection(
  self : AudioPatch[K],
) -> PatchRejection[K]? {
  self.rejection.details()
}

///|
/// This running patch, its cells included, with keyed writes addressed by
/// the slots of `template`: slot `i` sets what this patch's template binds
/// to the key `template` binds at slot `i`, and a key it does not bind
/// reports `UnknownKey`. Its rejections are its own. A voice still playing
/// an older template takes writes staged for the newer one through it.
/// Allocates.
pub fn[K : Eq] AudioPatch::rebind(
  self : AudioPatch[K],
  patch : Patch[K],
) -> AudioPatch[K] {
  AudioPatch::of(
    self.raw,
    self.bindings,
    self.bindings.slots.rekey(patch.template.bindings.slots.keys),
    self.cells,
  )
}

///|
/// This running patch, slot `i` naming `keys[i]`; itself when its slots
/// already do.
fn[K : Eq] AudioPatch::rekeyed(
  self : AudioPatch[K],
  keys : ReadOnlyArray[K],
) -> AudioPatch[K] {
  let slots = self.slots.rekey(keys)
  if physical_equal(slots, self.slots) {
    self
  } else {
    AudioPatch::of(self.raw, self.bindings, slots, self.cells)
  }
}

///|
/// A settable parameter of a live node, resolved once against an analyzed
/// template. Every patch compiled from that template has it, so writing to
/// it cannot fail.
#derive(Debug, Eq)
pub struct ParamTarget {
  priv raw : @model.ParamTarget
}

///|
pub extend ParamTarget with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ParamTarget with Eq::{not_equal, equal}

///|
/// The name of the target's node.
pub fn ParamTarget::node(self : ParamTarget) -> String {
  self.raw.name
}

///|
pub fn ParamTarget::param(self : ParamTarget) -> NodeParam {
  self.raw.param
}

///|
/// Returns true when a voice using this compiled patch can be safely reclaimed.
///
/// Two-stage check:
/// 1. All ADSR nodes must be in Idle stage (envelope has finished)
/// 2. The last output buffer must be silent (all samples below threshold)
///
/// WHY two stages: ADSR-only detection would cut voices with downstream delay
/// or feedback tails that are still audible. Energy-only detection would keep
/// voices alive during sustain (where output is non-zero but expected).
pub fn[K] AudioPatch::has_finished(self : AudioPatch[K]) -> Bool {
  self.raw.is_voice_finished()
}

///|
/// Reset mutable runtime state and restore compile-time node parameters.
pub fn[K] AudioPatch::reset(self : AudioPatch[K]) -> Unit {
  self.raw.reset_runtime_state()
  self.bindings.reset_cells(self.cells)
}

///|
/// Mark the waveforms this patch's sample players still play in a scan of
/// their store (`SampleStore::begin_scan`, ADR-0026). Allocates nothing.
pub fn[K] AudioPatch::mark_samples(self : AudioPatch[K]) -> Unit {
  self.raw.mark_samples()
}
