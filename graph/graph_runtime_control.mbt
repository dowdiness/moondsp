///|
/// Why a keyed control changes nothing.
#derive(Debug, Eq)
pub(all) enum GraphControlError[K] {
  UnknownKey(K)
  /// A slot no key of the graph's template has.
  UnknownSlot(ControlSlot)
  /// The key, the node and parameter of its target, and the converted value
  /// outside the parameter's domain.
  InvalidParamValue(K, String, GraphParam, Double)
  /// The key binds a gate, which takes only 0 or 1.
  InvalidGateValue(K, Double)
  /// The key, and the voice-frame parameter whose range does not hold the
  /// value.
  InvalidVoiceValue(K, VoiceParam, Double)
  /// The batch took more pushes than its capacity since its last `clear`.
  BatchCapacityExceeded
}

///|
pub extend GraphControlError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GraphControlError with Eq::{not_equal, equal}

///|
pub impl[K : Debug] Show for GraphControlError[K] with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphControlError with Show::{to_string, output}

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
/// The keyed reason for `rejection`, reading the key by slot.
fn[K] SlotTable::control_error(
  self : SlotTable[K],
  rejection : @runtime.ControlRejection,
) -> GraphControlError[K] {
  let keys = self.keys
  match rejection {
    BatchCapacityExceeded => BatchCapacityExceeded
    UnknownSlot(slot) =>
      if slot >= 0 && slot < keys.length() {
        UnknownKey(keys[slot])
      } else {
        UnknownSlot({ index: slot, })
      }
    Rejected(slot, target, value) =>
      match self.table.row(slot).unwrap()[target] {
        Graph(target, unit~, scale~) =>
          InvalidParamValue(
            keys[slot],
            target.node(),
            target.param(),
            unit.convert(value) * scale,
          )
        Gate(_) => InvalidGateValue(keys[slot], value)
        Voice(param) => InvalidVoiceValue(keys[slot], param, value)
      }
  }
}

///|
/// Why `graph` refuses `value` for `slot`, or `None`. Allocates nothing when
/// it takes it.
fn[K] SlotTable::check(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  slot : ControlSlot,
  value : Double,
) -> GraphControlError[K]? {
  match self.table.check(graph, slot.index, value) {
    None => None
    Some(rejection) => Some(self.control_error(rejection))
  }
}

///|
/// Set `value` on every target of `slot`, which `check` took.
fn[K] SlotTable::apply(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  slot : ControlSlot,
  value : Double,
) -> Unit {
  self.table.apply(graph, slot.index, value)
}

///|
/// Check `value` for `slot`, then set it.
fn[K] SlotTable::write(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  slot : ControlSlot,
  value : Double,
) -> GraphControlError[K]? {
  match self.table.write(graph, slot.index, value) {
    None => None
    Some(rejection) => Some(self.control_error(rejection))
  }
}

///|
/// Why `graph` refuses `batch`, or `None`.
fn[K] SlotTable::check_batch(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  batch : ControlBatch[K],
) -> GraphControlError[K]? {
  match self.table.check_batch(graph, batch.raw) {
    None => None
    Some(rejection) => Some(self.control_error(rejection))
  }
}

///|
/// Set `batch` in order, which `check_batch` took.
fn[K] SlotTable::apply_batch(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  batch : ControlBatch[K],
) -> Unit {
  self.table.apply_batch(graph, batch.raw)
}

///|
/// Check the whole batch, then set it in order.
fn[K] SlotTable::update(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  batch : ControlBatch[K],
) -> GraphControlError[K]? {
  match self.table.update(graph, batch.raw) {
    None => None
    Some(rejection) => Some(self.control_error(rejection))
  }
}

///|
/// Resolve `key` and write it to `graph`.
fn[K : Eq] SlotTable::set(
  self : SlotTable[K],
  graph : @runtime.CompiledGraph,
  key : K,
  value : Double,
) -> GraphControlError[K]? {
  let index = self.index_of(key)
  guard index >= 0 else { return Some(UnknownKey(key)) }
  self.write(graph, { index, }, value)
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
/// `unit.convert(value) * scale`, a gate opens at 1 and closes at 0. `None`
/// when applied; otherwise why nothing changed. Allocates nothing on success.
pub fn[K] Dsp::write(
  self : Dsp[K],
  slot : ControlSlot,
  value : Double,
) -> GraphControlError[K]? {
  self.slots.write(self.raw.raw_graph(), slot, value)
}

///|
/// Resolve `key` and `write` it. Allocates nothing on success.
pub fn[K : Eq] Dsp::set(
  self : Dsp[K],
  key : K,
  value : Double,
) -> GraphControlError[K]? {
  self.slots.set(self.raw.raw_graph(), key, value)
}

///|
/// Check the whole batch, then set it in order, or report the first rejected
/// write and change nothing. `None` when applied. Allocates nothing on
/// success.
pub fn[K] Dsp::set_all(
  self : Dsp[K],
  batch : ControlBatch[K],
) -> GraphControlError[K]? {
  self.slots.update(self.raw.raw_graph(), batch)
}

///|
/// What `set_all(batch)` would report, changing nothing.
pub fn[K] Dsp::check_all(
  self : Dsp[K],
  batch : ControlBatch[K],
) -> GraphControlError[K]? {
  self.slots.check_batch(self.raw.raw_graph(), batch)
}

///|
/// The targets `slot` sets in this graph, in binding order; `None` when it
/// sets none. Allocates nothing.
pub fn[K] Dsp::targets(
  self : Dsp[K],
  slot : ControlSlot,
) -> ReadOnlyArray[BoundTarget]? {
  self.slots.targets(slot)
}

///|
/// This running graph, its slots those of `keys`, for value writes: slot `i`
/// sets the parameter and voice-frame targets this graph's template binds to
/// the key `keys` binds at slot `i`, never a gate, and an unbound key's slot
/// reports `UnknownKey`. Allocates.
pub fn[K : Eq] Dsp::values_by(self : Dsp[K], keys : BoundTemplate[K]) -> Dsp[K] {
  { raw: self.raw, slots: self.slots.values_by(keys.bindings.slots.keys), }
}

///|
/// This running graph, slot `i` naming `keys[i]`.
fn[K : Eq] Dsp::addressed_by(self : Dsp[K], keys : ReadOnlyArray[K]) -> Dsp[K] {
  let slots = self.slots.rekey(keys)
  if physical_equal(slots, self.slots) {
    self
  } else {
    { raw: self.raw, slots, }
  }
}

///|
/// Write `slot`; see `Dsp::write`.
pub fn[K] StereoDsp::write(
  self : StereoDsp[K],
  slot : ControlSlot,
  value : Double,
) -> GraphControlError[K]? {
  self.slots.write(self.raw.raw_graph(), slot, value)
}

///|
/// Resolve `key` and `write` it; see `Dsp::set`.
pub fn[K : Eq] StereoDsp::set(
  self : StereoDsp[K],
  key : K,
  value : Double,
) -> GraphControlError[K]? {
  self.slots.set(self.raw.raw_graph(), key, value)
}

///|
/// Check the whole batch, then set it in order; see `Dsp::set_all`.
pub fn[K] StereoDsp::set_all(
  self : StereoDsp[K],
  batch : ControlBatch[K],
) -> GraphControlError[K]? {
  self.slots.update(self.raw.raw_graph(), batch)
}

///|
/// What `set_all(batch)` would report, changing nothing.
pub fn[K] StereoDsp::check_all(
  self : StereoDsp[K],
  batch : ControlBatch[K],
) -> GraphControlError[K]? {
  self.slots.check_batch(self.raw.raw_graph(), batch)
}

///|
/// This running graph, slot `i` naming `keys[i]`; see `Dsp::addressed_by`.
fn[K : Eq] StereoDsp::addressed_by(
  self : StereoDsp[K],
  keys : ReadOnlyArray[K],
) -> StereoDsp[K] {
  let slots = self.slots.rekey(keys)
  if physical_equal(slots, self.slots) {
    self
  } else {
    { raw: self.raw, slots, }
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
/// Whether this graph takes `value` for `target`, a target of the template
/// it was compiled from: a parameter takes `unit.convert(value) * scale` in
/// its domain, a gate 0 or 1, a voice-frame parameter a value in its range.
/// Allocates nothing.
pub fn[K] Dsp::accepts(
  self : Dsp[K],
  target : BoundTarget,
  value : Double,
) -> Bool {
  @runtime.SlotTarget::accepts(target, self.raw.raw_graph(), value)
}

///|
/// Set `target`, a target of the template this graph was compiled from, to
/// `value`, which `accepts` took: a gate opens at 1 and closes at 0, and a
/// voice-frame target sets nothing. Allocates nothing.
pub fn[K] Dsp::assign(
  self : Dsp[K],
  target : BoundTarget,
  value : Double,
) -> Unit {
  @runtime.SlotTarget::apply(target, self.raw.raw_graph(), value)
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
/// Reset mutable runtime state and restore compile-time node parameters.
pub fn[K] Dsp::reset_runtime_state(self : Dsp[K]) -> Unit {
  self.raw.reset_runtime_state()
}

///|
/// Mark the waveforms this graph's sample players still play in a scan of
/// their store (`SampleStore::begin_scan`, ADR-0026). Allocates nothing.
pub fn[K] Dsp::mark_samples(self : Dsp[K]) -> Unit {
  self.raw.mark_samples()
}
