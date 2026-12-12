///|
/// Flat, field-less status returned by zero-allocation control updates.
/// Detailed off-thread diagnostics remain available via `last_rejection()`.
#derive(Debug, Eq)
pub(all) enum ControlStatus {
  Applied
  /// The key is not bound (or has a different kind: gate vs numeric), or the
  /// slot names a key the patch does not bind.
  UnknownKey
  /// A handle no key of the patch's template has (or wrong handle kind).
  UnknownHandle
  /// A parameter's domain does not hold the converted value.
  InvalidParamValue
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
  UnknownKey(key~ : K, entry~ : Int32?)
  UnknownHandle(entry~ : Int32?)
  /// The key, the node and parameter of its target, and the converted value
  /// outside the parameter's domain.
  InvalidParamValue(
    key~ : K,
    node~ : Int32,
    param~ : NodeParam,
    value~ : Double,
    entry~ : Int32?,
  )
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
/// target meaning the slot names no compatible row, and return the status.
fn[K] Rejection::refuse(
  self : Rejection[K],
  slots : SlotTable[K],
  slot : Int32,
  target : Int32?,
  value : Double,
) -> ControlStatus {
  let status : ControlStatus = match target {
    None =>
      if slot >= 0 && slot < slots.keys.length() && slots.rows[slot] is None {
        UnknownKey
      } else {
        UnknownHandle
      }
    Some(_) =>
      match slots.rows[slot] {
        Some(Numeric(_)) => InvalidParamValue
        Some(Gate(_)) | None => UnknownHandle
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
    (UnknownKey, None) => UnknownKey(key=self.unbound[0], entry~)
    (UnknownKey, Some(slot)) => UnknownKey(key=keys[slot], entry~)
    (UnknownHandle, _) => UnknownHandle(entry~)
    (InvalidParamValue, slot) => {
      let slot = slot.unwrap()
      match self.slots.rows[slot] {
        Some(Numeric(targets)) => {
          let binding = targets[self.target.unwrap()]
          InvalidParamValue(
            key=keys[slot],
            node=binding.target.node(),
            param=binding.target.param(),
            value=binding.unit.convert(value) * binding.scale,
            entry~,
          )
        }
        Some(Gate(_)) | None => UnknownHandle(entry~)
      }
    }
  }
  Some(details)
}

///|
/// Why a `ControlBatch` cannot be made.
#derive(Debug, Eq)
pub(all) suberror ControlBatchError {
  NegativeCapacity(Int32)
}

///|
pub extend ControlBatchError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlBatchError with Eq::{not_equal, equal}

///|
pub impl Show for ControlBatchError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend ControlBatchError with Show::{to_string, output}

///|
/// Staged typed control writes, checked whole and then applied in order by a
/// patch owner's `apply`. Its capacity is fixed when it is made, off the
/// audio thread; staging into it allocates nothing.
///
/// Staging methods return `Unit` so calls cascade with `..`:
/// `runtime.apply(batch..clear()..set(cutoff, 1200.0)..gate_on(gate))`.
#warnings("-unused_type_variable")
pub struct ControlBatch[K] {
  priv raw : @runtime.ControlBatch
}

///|
/// An empty control batch taking up to `capacity` writes.
pub fn[K] ControlBatch::ControlBatch(
  capacity~ : Int32,
) -> ControlBatch[K] raise ControlBatchError {
  guard @runtime.ControlBatch::with_capacity(capacity) is Some(raw) else {
    raise NegativeCapacity(capacity)
  }
  { raw, }
}

///|
/// Empty the batch, and lift the poison of an overflow.
pub fn[K] ControlBatch::clear(self : ControlBatch[K]) -> Unit {
  self.raw.clear()
}

///|
/// Stage numeric `value` for `handle`. Writing past capacity poisons the batch
/// until `clear` (`is_overflowed() == true`), causing `apply` to report
/// `CapacityExceeded`.
pub fn[K] ControlBatch::set(
  self : ControlBatch[K],
  handle : ParamHandle[K],
  value : Double,
) -> Unit {
  ignore(self.raw.push(handle.index, value))
}

///|
/// Stage a boolean gate write (`open`) for `handle`. Writing past capacity
/// poisons the batch until `clear`.
pub fn[K] ControlBatch::set_gate(
  self : ControlBatch[K],
  handle : GateHandle[K],
  open : Bool,
) -> Unit {
  ignore(self.raw.push_gate(handle.index, open))
}

///|
/// Stage a gate-on event (`true`) for an ADSR gate `handle`. Writing past
/// capacity poisons the batch until `clear`.
pub fn[K] ControlBatch::gate_on(
  self : ControlBatch[K],
  handle : GateHandle[K],
) -> Unit {
  ignore(self.raw.push_gate(handle.index, true))
}

///|
/// Stage a gate-off event (`false`) for an ADSR gate `handle`. Writing past
/// capacity poisons the batch until `clear`.
pub fn[K] ControlBatch::gate_off(
  self : ControlBatch[K],
  handle : GateHandle[K],
) -> Unit {
  ignore(self.raw.push_gate(handle.index, false))
}

///|
/// Number of staged writes.
pub fn[K] ControlBatch::length(self : ControlBatch[K]) -> Int32 {
  self.raw.length()
}

///|
/// Maximum number of writes this batch can hold.
pub fn[K] ControlBatch::capacity(self : ControlBatch[K]) -> Int32 {
  self.raw.capacity()
}

///|
/// Whether this batch has reached its capacity.
pub fn[K] ControlBatch::is_full(self : ControlBatch[K]) -> Bool {
  self.raw.length() >= self.raw.capacity()
}

///|
/// Whether a write exceeded this batch's capacity since its last `clear`.
pub fn[K] ControlBatch::is_overflowed(self : ControlBatch[K]) -> Bool {
  self.raw.overflowed()
}

///|
/// Whether the `index`-th staged write is a gate write.
pub fn[K] ControlBatch::is_gate(self : ControlBatch[K], index : Int32) -> Bool {
  self.raw.is_gate(index)
}

///|
/// Whether the `index`-th staged write targets gate `handle`. Allocates nothing.
pub fn[K] ControlBatch::matches_gate(
  self : ControlBatch[K],
  index : Int32,
  handle : GateHandle[K],
) -> Bool {
  self.raw.is_gate(index) && self.raw.slot(index) == handle.index
}

///|
/// Whether this batch contains any write targeting `handle`. Allocates nothing.
pub fn[K] ControlBatch::contains_gate(
  self : ControlBatch[K],
  handle : GateHandle[K],
) -> Bool {
  for index in 0..<self.raw.length() {
    if self.raw.is_gate(index) && self.raw.slot(index) == handle.index {
      return true
    }
  }
  false
}

///|
/// The numeric value of the `index`-th staged write, which is below `length()`.
pub fn[K] ControlBatch::value(self : ControlBatch[K], index : Int32) -> Double {
  self.raw.value(index)
}

///|
/// Why `graph` refuses numeric `value` for `handle`, recorded in `rejection`,
/// or `Applied`. Allocates nothing.
fn[K] SlotTable::check_param(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  slot : Int32,
  value : Double,
  rejection : Rejection[K],
) -> ControlStatus {
  guard self.row(slot) is Some(Numeric(targets)) else {
    return rejection.refuse(self, slot, None, value)
  }
  for target in 0..<targets.length() {
    if !targets[target].accepts(graph, value) {
      return rejection.refuse(self, slot, Some(target), value)
    }
  }
  Applied
}

///|
/// Why `graph` refuses a gate write for `slot`, recorded in `rejection`, or
/// `Applied`. Since gate values are typed `Bool`, only handle validity is
/// checked. Allocates nothing.
fn[K] SlotTable::check_gate(
  self : SlotTable[K],
  slot : Int32,
  open : Bool,
  rejection : Rejection[K],
) -> ControlStatus {
  guard self.row(slot) is Some(Gate(_)) else {
    return rejection.refuse(self, slot, None, if open { 1.0 } else { 0.0 })
  }
  Applied
}

///|
/// Set numeric `value` on every target of `slot` in `graph`,
/// which `check_param` took.
fn[K] SlotTable::apply_param(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  slot : Int32,
  value : Double,
) -> Unit {
  guard self.rows[slot] is Some(Numeric(targets)) else { return }
  for target in 0..<targets.length() {
    targets[target].apply(graph, value)
  }
}

///|
/// Set gate `open` on every target of `slot` in `graph`, which `check_gate`
/// took.
fn[K] SlotTable::apply_gate(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  slot : Int32,
  open : Bool,
) -> Unit {
  guard self.rows[slot] is Some(Gate(targets)) else { return }
  for target in 0..<targets.length() {
    graph.gate(targets[target].live, open)
  }
}

///|
/// Check numeric `value` for `handle`, then set it.
fn[K] SlotTable::write_param(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  handle : ParamHandle[K],
  value : Double,
  rejection : Rejection[K],
) -> ControlStatus {
  let status = self.check_param(graph, handle.index, value, rejection)
  if !(status is Applied) {
    return status
  }
  self.apply_param(graph, handle.index, value)
  Applied
}

///|
/// Check gate `handle`, then set `open`.
fn[K] SlotTable::write_gate(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  handle : GateHandle[K],
  open : Bool,
  rejection : Rejection[K],
) -> ControlStatus {
  let status = self.check_gate(handle.index, open, rejection)
  if !(status is Applied) {
    return status
  }
  self.apply_gate(graph, handle.index, open)
  Applied
}

///|
/// Why `graph` refuses `update`, recorded in `rejection` with the index of
/// the refused write, or `Applied`.
fn[K] SlotTable::check_update(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  batch : ControlBatch[K],
  rejection : Rejection[K],
) -> ControlStatus {
  guard !batch.raw.overflowed() else { return rejection.overflow(self) }
  for index in 0..<batch.raw.length() {
    let slot = batch.raw.slot(index)
    let status = if batch.raw.is_gate(index) {
      self.check_gate(slot, batch.raw.gate_value(index), rejection)
    } else {
      self.check_param(graph, slot, batch.raw.value(index), rejection)
    }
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
  batch : ControlBatch[K],
) -> Unit {
  for index in 0..<batch.raw.length() {
    let slot = batch.raw.slot(index)
    if batch.raw.is_gate(index) {
      self.apply_gate(graph, slot, batch.raw.gate_value(index))
    } else {
      self.apply_param(graph, slot, batch.raw.value(index))
    }
  }
}

///|
/// Check the whole batch, then set it in order.
fn[K] SlotTable::update(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  batch : ControlBatch[K],
  rejection : Rejection[K],
) -> ControlStatus {
  let status = self.check_update(graph, batch, rejection)
  if !(status is Applied) {
    return status
  }
  self.apply_update(graph, batch)
  Applied
}

///|
/// The numeric control handle of `key` in this runtime's template, or `None`
/// when `key` is unbound or is a gate key.
pub fn[K : Eq] PatchRuntime::control(
  self : PatchRuntime[K],
  key : K,
) -> ParamHandle[K]? {
  self.current_instance().slots.param_handle(key)
}

///|
/// The gate control handle of `key` in this runtime's template, or `None` when
/// `key` is unbound or is not a gate key.
pub fn[K : Eq] PatchRuntime::gate_control(
  self : PatchRuntime[K],
  key : K,
) -> GateHandle[K]? {
  self.current_instance().slots.gate_handle(key)
}

///|
/// Whether `set_handle(handle, value)` would be accepted without mutating
/// state. On refusal, records the rejection (with optional batch `entry`
/// index). Allocates nothing.
pub fn[K] PatchRuntime::check_handle(
  self : PatchRuntime[K],
  handle : ParamHandle[K],
  value : Double,
  entry? : Int32,
) -> ControlStatus {
  let rejection = self.rejection
  let status = match self.swap_state {
    None =>
      self.active.slots.check_param(
        self.active.raw,
        handle.index,
        value,
        rejection,
      )
    Some(Crossfade(crossfader~, pending~)) if !crossfader.is_active() =>
      pending.slots.check_param(pending.raw, handle.index, value, rejection)
    Some(Cut(pending)) | Some(Crossfade(pending~, ..)) => {
      let status = self.active.slots.check_param(
        self.active.raw,
        handle.index,
        value,
        rejection,
      )
      if !(status is Applied) {
        status
      } else {
        pending.slots.check_param(pending.raw, handle.index, value, rejection)
      }
    }
  }
  if !(status is Applied) {
    rejection.entry = entry
  }
  status
}

///|
/// Set every numeric target of `handle` to `value` in the active and any
/// pending patch. Allocates nothing.
pub fn[K] PatchRuntime::set_handle(
  self : PatchRuntime[K],
  handle : ParamHandle[K],
  value : Double,
) -> ControlStatus {
  let rejection = self.rejection
  match self.swap_state {
    None =>
      self.active.slots.write_param(self.active.raw, handle, value, rejection)
    Some(Crossfade(crossfader~, pending~)) if !crossfader.is_active() =>
      pending.slots.write_param(pending.raw, handle, value, rejection)
    Some(Cut(pending)) | Some(Crossfade(pending~, ..)) => {
      let active = self.active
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
      active.slots.apply_param(active.raw, handle.index, value)
      pending.slots.apply_param(pending.raw, handle.index, value)
      Applied
    }
  }
}

///|
/// Set every envelope gate target of `handle` open (`true`) or closed
/// (`false`) in the active and any pending patch. Allocates nothing.
pub fn[K] PatchRuntime::set_gate_handle(
  self : PatchRuntime[K],
  handle : GateHandle[K],
  open : Bool,
) -> ControlStatus {
  let rejection = self.rejection
  match self.swap_state {
    None =>
      self.active.slots.write_gate(self.active.raw, handle, open, rejection)
    Some(Crossfade(crossfader~, pending~)) if !crossfader.is_active() =>
      pending.slots.write_gate(pending.raw, handle, open, rejection)
    Some(Cut(pending)) | Some(Crossfade(pending~, ..)) => {
      let active = self.active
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
      Applied
    }
  }
}

///|
/// Resolve numeric `key` and write `value` to the active and any pending patch.
/// Allocates nothing.
pub fn[K : Eq] PatchRuntime::set(
  self : PatchRuntime[K],
  key : K,
  value : Double,
) -> ControlStatus {
  let current = self.current_instance()
  guard current.slots.param_handle(key) is Some(handle) else {
    return self.rejection.unbound_key(current.slots, key)
  }
  self.set_handle(handle, value)
}

///|
/// Resolve gate `key` and set it open (`true`) or closed (`false`) in the
/// active and any pending patch. Allocates nothing.
pub fn[K : Eq] PatchRuntime::set_gate(
  self : PatchRuntime[K],
  key : K,
  open : Bool,
) -> ControlStatus {
  let current = self.current_instance()
  guard current.slots.gate_handle(key) is Some(handle) else {
    return self.rejection.unbound_key(current.slots, key)
  }
  self.set_gate_handle(handle, open)
}

///|
/// Check the whole `batch`, then apply it in order to the active and any
/// pending patch, or report the first rejected write and change nothing.
/// `Applied` when applied. Allocates nothing.
pub fn[K] PatchRuntime::apply(
  self : PatchRuntime[K],
  batch : ControlBatch[K],
) -> ControlStatus {
  let rejection = self.rejection
  match self.swap_state {
    None => self.active.slots.update(self.active.raw, batch, rejection)
    Some(Crossfade(crossfader~, pending~)) if !crossfader.is_active() =>
      pending.slots.update(pending.raw, batch, rejection)
    Some(Cut(pending)) | Some(Crossfade(pending~, ..)) => {
      let active = self.active
      let status = active.slots.check_update(active.raw, batch, rejection)
      if !(status is Applied) {
        return status
      }
      let pending_status = pending.slots.check_update(
        pending.raw,
        batch,
        rejection,
      )
      if !(pending_status is Applied) {
        return pending_status
      }
      active.slots.apply_update(active.raw, batch)
      pending.slots.apply_update(pending.raw, batch)
      Applied
    }
  }
}

///|
/// What `apply(batch)` would report, changing nothing in the runtime; a
/// rejection is recorded for `last_rejection`. Allocates nothing.
pub fn[K] PatchRuntime::check(
  self : PatchRuntime[K],
  batch : ControlBatch[K],
) -> ControlStatus {
  let rejection = self.rejection
  match self.swap_state {
    None => self.active.slots.check_update(self.active.raw, batch, rejection)
    Some(Crossfade(crossfader~, pending~)) if !crossfader.is_active() =>
      pending.slots.check_update(pending.raw, batch, rejection)
    Some(Cut(pending)) | Some(Crossfade(pending~, ..)) => {
      let status = self.active.slots.check_update(
        self.active.raw,
        batch,
        rejection,
      )
      if !(status is Applied) {
        return status
      }
      pending.slots.check_update(pending.raw, batch, rejection)
    }
  }
}

///|
/// Atomically validate `batch`, reset runtime state, and apply `batch`.
/// Allocates nothing.
pub fn[K] PatchRuntime::restart(
  self : PatchRuntime[K],
  batch : ControlBatch[K],
) -> ControlStatus {
  let target = match self.swap_state {
    Some(Cut(pending)) | Some(Crossfade(pending~, ..)) => pending
    None => self.active
  }
  let status = target.slots.check_update(target.raw, batch, self.rejection)
  if !(status is Applied) {
    return status
  }
  self.reset()
  self.active.slots.apply_update(self.active.raw, batch)
  Applied
}

///|
/// The index, in its update, of the write the last refused `apply`, `check`
/// or `restart` refused; `None` for an overflowed update or a refused single
/// write. Meaningful only right after such a refusal. Allocates nothing, so
/// an audio thread may read it.
pub fn[K] PatchRuntime::refused_entry(self : PatchRuntime[K]) -> Int32? {
  self.rejection.entry
}

///|
/// What the last control this runtime rejected was, by key, target and value;
/// `None` before the first rejection. Later successful controls leave it.
/// Allocates, so read it off the audio thread.
pub fn[K] PatchRuntime::last_rejection(
  self : PatchRuntime[K],
) -> PatchRejection[K]? {
  self.rejection.details()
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
/// The authoring index of the target's node.
pub fn ParamTarget::node(self : ParamTarget) -> Int32 {
  self.raw.node
}

///|
pub fn ParamTarget::param(self : ParamTarget) -> NodeParam {
  self.raw.param
}
