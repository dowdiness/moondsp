///|
/// Why a keyed control changes nothing. Returning one allocates nothing; the
/// owner's `last_rejection` names the key, target and value.
#derive(Debug, Eq)
pub(all) enum GraphControlError {
  /// The key is not bound, or the slot names a key the graph does not bind.
  UnknownKey
  /// A slot no key of the graph's template has.
  UnknownSlot
  /// A parameter's domain does not hold the converted value.
  InvalidParamValue
  /// A gate takes only 0 or 1.
  InvalidGateValue
  /// A cell's range does not hold the value.
  InvalidCellValue
  /// The batch took more pushes than its capacity since its last `clear`.
  BatchCapacityExceeded
}

///|
pub extend GraphControlError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GraphControlError with Eq::{not_equal, equal}

///|
pub impl Show for GraphControlError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphControlError with Show::{to_string, output}

///|
/// What a graph owner's last rejected control was: its `last_rejection`, one
/// case for each `GraphControlError`. `entry` is the index of the refused
/// write in the batch `set_all`, `check_all` or `restart` took, or `None`
/// for a single write.
#derive(Debug, Eq)
pub(all) enum GraphRejection[K] {
  UnknownKey(K, entry~ : Int32?)
  UnknownSlot(ControlSlot, entry~ : Int32?)
  /// The key, the node and parameter of its target, and the converted value
  /// outside the parameter's domain.
  InvalidParamValue(K, String, GraphParam, Double, entry~ : Int32?)
  /// The key binds a gate, which takes only 0 or 1.
  InvalidGateValue(K, Double, entry~ : Int32?)
  /// The key, and the name of the cell whose range does not hold the value.
  InvalidCellValue(K, String, Double, entry~ : Int32?)
  BatchCapacityExceeded
}

///|
pub extend GraphRejection with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GraphRejection with Eq::{not_equal, equal}

///|
pub impl[K : Debug] Show for GraphRejection[K] with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphRejection with Show::{to_string, output}

///|
/// Where a graph owner records its last rejected control. It is made with
/// the owner, and a rejection overwrites it in place, allocating nothing: the
/// slots and key it keeps are references to existing values.
priv struct Rejection[K] {
  mut error : GraphControlError?
  /// The slots whose table refused the control.
  mut slots : SlotTable[K]
  /// The refused write's slot; -1 for an overflowed batch.
  mut slot : Int32
  /// The index, in the slot's row, of the target that refused the value; -1
  /// when no target did.
  mut target : Int32
  /// The refused value.
  mut value : Double
  /// The index of the refused write in its batch; -1 for a single write.
  mut entry : Int32
  /// The unbound key `set` took, or empty. Its capacity of one holds it
  /// without growing.
  unbound : Array[K]
}

///|
fn[K] Rejection::Rejection(slots : SlotTable[K]) -> Rejection[K] {
  {
    error: None,
    slots,
    slot: -1,
    target: -1,
    value: 0.0,
    entry: -1,
    unbound: Array(capacity=1),
  }
}

///|
/// Record that `slots` refused `value` at target `target` of slot `slot`, a
/// target of -1 meaning the slot names no row, and return the code.
/// Allocates nothing.
fn[K] Rejection::refuse(
  self : Rejection[K],
  slots : SlotTable[K],
  slot : Int32,
  target : Int32,
  value : Double,
) -> GraphControlError {
  let error : GraphControlError = if target < 0 {
    if slot >= 0 && slot < slots.keys.length() {
      UnknownKey
    } else {
      UnknownSlot
    }
  } else {
    match slots.rows[slot].unwrap()[target] {
      Graph(_, ..) => InvalidParamValue
      Gate(_) => InvalidGateValue
      Cell(_, ..) => InvalidCellValue
    }
  }
  self.record(slots, slot, target, value, error)
}

///|
/// Record that a batch overflowed. Allocates nothing.
fn[K] Rejection::overflow(
  self : Rejection[K],
  slots : SlotTable[K],
) -> GraphControlError {
  self.record(slots, -1, -1, 0.0, BatchCapacityExceeded)
}

///|
fn[K] Rejection::record(
  self : Rejection[K],
  slots : SlotTable[K],
  slot : Int32,
  target : Int32,
  value : Double,
  error : GraphControlError,
) -> GraphControlError {
  self.slots = slots
  self.slot = slot
  self.target = target
  self.value = value
  self.entry = -1
  self.unbound.clear()
  self.error = Some(error)
  error
}

///|
/// Record that `slots` do not bind `key`. Allocates nothing.
fn[K] Rejection::unbound_key(
  self : Rejection[K],
  slots : SlotTable[K],
  key : K,
) -> GraphControlError {
  self.slots = slots
  self.entry = -1
  self.unbound.clear()
  self.unbound.push(key)
  self.error = Some(UnknownKey)
  UnknownKey
}

///|
/// The last recorded rejection, or `None` before the first. Allocates.
fn[K] Rejection::details(self : Rejection[K]) -> GraphRejection[K]? {
  guard self.error is Some(error) else { return None }
  let keys = self.slots.keys
  let slot = self.slot
  let value = self.value
  let entry = if self.entry >= 0 { Some(self.entry) } else { None }
  let details : GraphRejection[K] = match error {
    BatchCapacityExceeded => BatchCapacityExceeded
    UnknownSlot => UnknownSlot({ index: slot, }, entry~)
    UnknownKey =>
      UnknownKey(
        if self.unbound.length() > 0 {
          self.unbound[0]
        } else {
          keys[slot]
        },
        entry~,
      )
    InvalidParamValue | InvalidGateValue | InvalidCellValue =>
      match self.slots.rows[slot].unwrap()[self.target] {
        Graph(target, unit~, scale~) =>
          InvalidParamValue(
            keys[slot],
            target.node(),
            target.param(),
            unit.convert(value) * scale,
            entry~,
          )
        Gate(_) => InvalidGateValue(keys[slot], value, entry~)
        Cell(_, name~, ..) => InvalidCellValue(keys[slot], name, value, entry~)
      }
  }
  Some(details)
}

///|
/// Staged (slot, value) writes, checked whole and then applied in order by a
/// graph owner's `set_all`. Its capacity is fixed when it is made, off the
/// audio thread; staging into it allocates nothing.
#warnings("-unused_type_variable")
pub struct ControlBatch[K] {
  priv raw : @runtime.ControlBatch
}

///|
/// An empty batch taking up to `capacity` writes. Aborts on a negative
/// capacity.
pub fn[K] ControlBatch::ControlBatch(capacity : Int32) -> ControlBatch[K] {
  { raw: @runtime.ControlBatch(capacity), }
}

///|
/// Empty the batch, and lift the poison of an overflow.
pub fn[K] ControlBatch::clear(self : ControlBatch[K]) -> Unit {
  self.raw.clear()
}

///|
/// Stage `value` for `slot`. A push past the capacity poisons the batch
/// until `clear`: `set_all` then reports `BatchCapacityExceeded`.
pub fn[K] ControlBatch::push(
  self : ControlBatch[K],
  slot : ControlSlot,
  value : Double,
) -> Unit {
  ignore(self.raw.push(slot.index, value))
}

///|
/// Number of staged writes.
pub fn[K] ControlBatch::length(self : ControlBatch[K]) -> Int32 {
  self.raw.length()
}

///|
/// The slot of the `index`-th staged write, which is below `length()`.
pub fn[K] ControlBatch::slot(
  self : ControlBatch[K],
  index : Int32,
) -> ControlSlot {
  { index: self.raw.slot(index), }
}

///|
/// The value of the `index`-th staged write, which is below `length()`.
pub fn[K] ControlBatch::value(self : ControlBatch[K], index : Int32) -> Double {
  self.raw.value(index)
}

///|
/// Why `graph` refuses `value` for `slot`, recorded in `rejection`, or
/// `None`. Allocates nothing.
fn[K] SlotTable::check(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  slot : ControlSlot,
  value : Double,
  rejection : Rejection[K],
) -> GraphControlError? {
  guard self.row(slot.index) is Some(row) else {
    return Some(rejection.refuse(self, slot.index, -1, value))
  }
  for target in 0..<row.length() {
    if !row[target].accepts(graph, value) {
      return Some(rejection.refuse(self, slot.index, target, value))
    }
  }
  None
}

///|
/// Set `value` on every target of `slot` in `graph` and its `cells`, which
/// `check` took.
fn[K] SlotTable::apply(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  cells : FixedArray[Double],
  slot : ControlSlot,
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
  slot : ControlSlot,
  value : Double,
  rejection : Rejection[K],
) -> GraphControlError? {
  if self.check(graph, slot, value, rejection) is Some(error) {
    return Some(error)
  }
  self.apply(graph, cells, slot, value)
  None
}

///|
/// Why `graph` refuses `batch`, recorded in `rejection` with the index of
/// the refused write, or `None`.
fn[K] SlotTable::check_batch(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  batch : ControlBatch[K],
  rejection : Rejection[K],
) -> GraphControlError? {
  guard !batch.raw.overflowed() else { return Some(rejection.overflow(self)) }
  for index in 0..<batch.raw.length() {
    if self.check(graph, batch.slot(index), batch.raw.value(index), rejection)
      is Some(error) {
      rejection.entry = index
      return Some(error)
    }
  }
  None
}

///|
/// Set `batch` in order, which `check_batch` took.
fn[K] SlotTable::apply_batch(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  cells : FixedArray[Double],
  batch : ControlBatch[K],
) -> Unit {
  for index in 0..<batch.raw.length() {
    self.apply(graph, cells, batch.slot(index), batch.raw.value(index))
  }
}

///|
/// Check the whole batch, then set it in order.
fn[K] SlotTable::update(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  cells : FixedArray[Double],
  batch : ControlBatch[K],
  rejection : Rejection[K],
) -> GraphControlError? {
  if self.check_batch(graph, batch, rejection) is Some(error) {
    return Some(error)
  }
  self.apply_batch(graph, cells, batch)
  None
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
) -> GraphControlError? {
  let index = self.index_of(key)
  guard index >= 0 else { return Some(rejection.unbound_key(self, key)) }
  self.write(graph, cells, { index, }, value, rejection)
}

///|
/// The slot of `key` in this graph's template, or `None` when it does not
/// bind `key`.
pub fn[K : Eq] Dsp::slot(self : Dsp[K], key : K) -> ControlSlot? {
  self.slots.slot(key)
}

///|
/// The slot of `key` in this graph's template, or `None` when it does not
/// bind `key`.
pub fn[K : Eq] StereoDsp::slot(self : StereoDsp[K], key : K) -> ControlSlot? {
  self.slots.slot(key)
}

///|
/// Set every target of `slot` to `value`: a parameter takes
/// `unit.convert(value) * scale`, a gate opens at 1 and closes at 0, a cell
/// takes the value as it is. `None` when applied; otherwise why nothing
/// changed, with the details in `last_rejection`. Allocates nothing.
pub fn[K] Dsp::write(
  self : Dsp[K],
  slot : ControlSlot,
  value : Double,
) -> GraphControlError? {
  self.slots.write(
    self.raw.raw_graph(),
    self.cells,
    slot,
    value,
    self.rejection,
  )
}

///|
/// Resolve `key` and `write` it. Allocates nothing.
pub fn[K : Eq] Dsp::set(
  self : Dsp[K],
  key : K,
  value : Double,
) -> GraphControlError? {
  self.slots.set(self.raw.raw_graph(), self.cells, key, value, self.rejection)
}

///|
/// Check the whole batch, then set it in order, or report the first rejected
/// write and change nothing. `None` when applied. Allocates nothing.
pub fn[K] Dsp::set_all(
  self : Dsp[K],
  batch : ControlBatch[K],
) -> GraphControlError? {
  self.slots.update(self.raw.raw_graph(), self.cells, batch, self.rejection)
}

///|
/// What `set_all(batch)` would report, changing nothing in the graph; a
/// rejection is recorded for `last_rejection`. Allocates nothing.
pub fn[K] Dsp::check_all(
  self : Dsp[K],
  batch : ControlBatch[K],
) -> GraphControlError? {
  self.slots.check_batch(self.raw.raw_graph(), batch, self.rejection)
}

///|
/// Start the graph afresh from `batch`, or change nothing: check the whole
/// batch, then reset the runtime state and the cells
/// (`reset_runtime_state`), then set the batch in order. `None` when
/// started; otherwise the first rejected write, as `check_all` reports it.
/// Allocates nothing.
pub fn[K] Dsp::restart(
  self : Dsp[K],
  batch : ControlBatch[K],
) -> GraphControlError? {
  let graph = self.raw.raw_graph()
  if self.slots.check_batch(graph, batch, self.rejection) is Some(error) {
    return Some(error)
  }
  self.reset_runtime_state()
  self.slots.apply_batch(graph, self.cells, batch)
  None
}

///|
/// The value of `cell`, a cell of the template this graph was compiled
/// from. Allocates nothing.
pub fn[K] Dsp::cell(self : Dsp[K], cell : CellRef) -> Double {
  self.cells[cell.index]
}

///|
/// Set `cell`, a cell of the template this graph was compiled from, to
/// `value`. `None` when set; otherwise `InvalidCellValue`, changing nothing,
/// with `last_rejection` naming the key of the cell's first binding.
/// Allocates nothing.
pub fn[K] Dsp::set_cell(
  self : Dsp[K],
  cell : CellRef,
  value : Double,
) -> GraphControlError? {
  let binding = self.bindings.cells[cell.index].binding
  let slots = self.bindings.slots
  guard self.bindings.target(binding).accepts(self.raw.raw_graph(), value) else {
    return Some(
      self.rejection.refuse(slots, binding.slot, binding.target, value),
    )
  }
  self.cells[cell.index] = value
  None
}

///|
/// The index, in its batch, of the write the last refused `set_all`,
/// `check_all` or `restart` refused; -1 when that refusal named no write
/// (an overflowed batch) or was a single write. Meaningful only right after
/// such a refusal. Allocates nothing, so an audio thread may read it.
pub fn[K] Dsp::refused_entry(self : Dsp[K]) -> Int32 {
  self.rejection.entry
}

///|
/// What the last control this graph rejected was, by key, target and value;
/// `None` before the first rejection. Later successful controls leave it.
/// Allocates, so read it off the audio thread.
pub fn[K] Dsp::last_rejection(self : Dsp[K]) -> GraphRejection[K]? {
  self.rejection.details()
}

///|
/// This running graph, its cells included, with keyed writes addressed by
/// the slots of `template`: slot `i` sets what this graph's template binds
/// to the key `template` binds at slot `i`, and a key it does not bind
/// reports `UnknownKey`. Its rejections are its own. A voice still playing
/// an older template takes writes staged for the newer one through it.
/// Allocates.
pub fn[K : Eq] Dsp::addressed_by(
  self : Dsp[K],
  template : BoundTemplate[K],
) -> Dsp[K] {
  Dsp::of(
    self.raw,
    self.bindings,
    self.bindings.slots.rekey(template.bindings.slots.keys),
    self.cells,
  )
}

///|
/// This running graph, slot `i` naming `keys[i]`; itself when its slots
/// already do.
fn[K : Eq] Dsp::rekeyed(self : Dsp[K], keys : ReadOnlyArray[K]) -> Dsp[K] {
  let slots = self.slots.rekey(keys)
  if physical_equal(slots, self.slots) {
    self
  } else {
    Dsp::of(self.raw, self.bindings, slots, self.cells)
  }
}

///|
/// Write `slot`; see `Dsp::write`.
pub fn[K] StereoDsp::write(
  self : StereoDsp[K],
  slot : ControlSlot,
  value : Double,
) -> GraphControlError? {
  self.slots.write(
    self.raw.raw_graph(),
    self.cells,
    slot,
    value,
    self.rejection,
  )
}

///|
/// Resolve `key` and `write` it; see `Dsp::set`.
pub fn[K : Eq] StereoDsp::set(
  self : StereoDsp[K],
  key : K,
  value : Double,
) -> GraphControlError? {
  self.slots.set(self.raw.raw_graph(), self.cells, key, value, self.rejection)
}

///|
/// Check the whole batch, then set it in order; see `Dsp::set_all`.
pub fn[K] StereoDsp::set_all(
  self : StereoDsp[K],
  batch : ControlBatch[K],
) -> GraphControlError? {
  self.slots.update(self.raw.raw_graph(), self.cells, batch, self.rejection)
}

///|
/// What `set_all(batch)` would report; see `Dsp::check_all`.
pub fn[K] StereoDsp::check_all(
  self : StereoDsp[K],
  batch : ControlBatch[K],
) -> GraphControlError? {
  self.slots.check_batch(self.raw.raw_graph(), batch, self.rejection)
}

///|
/// The last control this graph rejected; see `Dsp::last_rejection`.
pub fn[K] StereoDsp::last_rejection(self : StereoDsp[K]) -> GraphRejection[K]? {
  self.rejection.details()
}

///|
/// This running graph, slot `i` naming `keys[i]`; see `Dsp::rekeyed`.
fn[K : Eq] StereoDsp::rekeyed(
  self : StereoDsp[K],
  keys : ReadOnlyArray[K],
) -> StereoDsp[K] {
  let slots = self.slots.rekey(keys)
  if physical_equal(slots, self.slots) {
    self
  } else {
    StereoDsp::of(self.raw, slots, self.cells)
  }
}

///|
/// A settable parameter of a live node, resolved once against an analyzed
/// template. Every graph compiled from that template has it, so writing to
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
pub fn ParamTarget::param(self : ParamTarget) -> GraphParam {
  graph_param_from_model(self.raw.param)
}

///|
/// The parameter `param` of the node named `node`; `None` when there is no
/// such node, the param is not settable, or the optimizer eliminated the node.
pub fn AnalyzedGraph::param_target(
  self : AnalyzedGraph,
  node : String,
  param : GraphParam,
) -> ParamTarget? {
  match self.raw().param_target(node, param.to_model()) {
    Ok(raw) => Some({ raw, })
    Err(_) => None
  }
}

///|
/// Returns true when a voice using this compiled graph can be safely reclaimed.
///
/// Two-stage check:
/// 1. All ADSR nodes must be in Idle stage (envelope has finished)
/// 2. The last output buffer must be silent (all samples below threshold)
///
/// WHY two stages: ADSR-only detection would cut voices with downstream delay
/// or feedback tails that are still audible. Energy-only detection would keep
/// voices alive during sustain (where output is non-zero but expected).
pub fn[K] Dsp::is_voice_finished(self : Dsp[K]) -> Bool {
  self.raw.is_voice_finished()
}

///|
/// Reset mutable runtime state and restore compile-time node parameters,
/// and give every cell its initial value. Allocates nothing.
pub fn[K] Dsp::reset_runtime_state(self : Dsp[K]) -> Unit {
  self.raw.reset_runtime_state()
  self.bindings.reset_cells(self.cells)
}

///|
/// Mark the waveforms this graph's sample players still play in a scan of
/// their store (`SampleStore::begin_scan`, ADR-0026). Allocates nothing.
pub fn[K] Dsp::mark_samples(self : Dsp[K]) -> Unit {
  self.raw.mark_samples()
}
