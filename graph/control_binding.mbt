///|
/// How a score value converts to the value its target takes.
#derive(Debug, Eq)
pub(all) enum ControlUnit {
  Linear
  /// MIDI note number to Hz.
  MidiToHz
}

///|
pub extend ControlUnit with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlUnit with Eq::{not_equal, equal}

///|
/// A score value in this unit, as its target takes it.
pub fn ControlUnit::convert(self : ControlUnit, value : Double) -> Double {
  match self {
    Linear => value
    MidiToHz => @dsp.midi_to_hz(value)
  }
}

///|
/// A target value back in score units.
fn ControlUnit::invert(self : ControlUnit, value : Double) -> Double {
  match self {
    Linear => value
    MidiToHz => @dsp.hz_to_midi(value)
  }
}

///|
/// The gate of a live envelope, resolved once against an analyzed template.
#valtype
#derive(Debug, Eq)
pub struct GateTarget {
  priv live : Int32
  priv node : Int32
}

///|
pub extend GateTarget with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GateTarget with Eq::{not_equal, equal}

///|
/// The authoring index of the target's envelope.
pub fn GateTarget::node(self : GateTarget) -> Int32 {
  self.node
}

///|
/// What a validated binding sets: a graph parameter of the template the map
/// was built against, through `unit` and times `scale`, or an envelope's gate.
#derive(Debug, Eq)
pub(all) enum BoundTarget {
  Param(ParamTarget, unit~ : ControlUnit, scale~ : Double)
  Gate(GateTarget)
}

///|
pub extend BoundTarget with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend BoundTarget with Eq::{not_equal, equal}

///|
/// A live DSP node parameter target. Separated structurally from `GateTarget`
/// so numeric writes never encounter gate targets.
#derive(Debug, Eq)
priv struct ParamBinding {
  target : ParamTarget
  unit : ControlUnit
  scale : Double
}

///|
fn ParamBinding::to_bound(self : ParamBinding) -> BoundTarget {
  Param(self.target, unit=self.unit, scale=self.scale)
}

///|
/// Whether `graph` takes numeric `value` for this parameter target.
fn ParamBinding::accepts(
  self : ParamBinding,
  graph : @runtime.CompiledGraph,
  value : Double,
) -> Bool {
  graph.param_accepts(self.target.raw, self.unit.convert(value) * self.scale)
}

///|
/// Set numeric `value`, which `accepts` took, in `graph`.
fn ParamBinding::apply(
  self : ParamBinding,
  graph : @runtime.CompiledGraph,
  value : Double,
) -> Unit {
  graph.assign(self.target.raw, self.unit.convert(value) * self.scale)
}

///|
/// A homogeneous slot row: either numeric targets or gate targets.
#derive(Debug, Eq)
priv enum SlotRow {
  Numeric(ReadOnlyArray[ParamBinding])
  Gate(ReadOnlyArray[GateTarget])
}

///|
fn SlotRow::to_bound_array(self : SlotRow) -> ReadOnlyArray[BoundTarget] {
  match self {
    Numeric(targets) =>
      ReadOnlyArray::makei(targets.length(), i => targets[i].to_bound())
    Gate(targets) =>
      ReadOnlyArray::makei(targets.length(), i => Gate(targets[i]))
  }
}

///|
fn SlotRow::bound_at(self : SlotRow, index : Int32) -> BoundTarget {
  match self {
    Numeric(targets) => targets[index].to_bound()
    Gate(targets) => Gate(targets[index])
  }
}

///|
/// Slots naming the targets of one template's graphs: slot `i` is the key
/// `keys[i]`, and sets the targets of row `i`, or nothing when the template
/// does not bind that key.
#derive(Debug, Eq)
priv struct SlotTable[K] {
  keys : ReadOnlyArray[K]
  rows : ReadOnlyArray[SlotRow?]
}

///|
/// The row of `slot`, or `None` when it names no row or one without targets.
fn[K] SlotTable::row(self : SlotTable[K], slot : Int32) -> SlotRow? {
  if slot >= 0 && slot < self.rows.length() {
    self.rows[slot]
  } else {
    None
  }
}

///|
/// Where a binding's target lives in its map's table: target `target` of
/// slot `slot`'s row.
#valtype
#derive(Debug, Eq)
priv struct BindingRef {
  slot : Int32
  target : Int32
}

///|
/// Proven-valid control bindings, validated against one AnalyzedGraph: each
/// graph target is a live node's settable param of that template. Only
/// `BoundTemplate::of` makes one.
#derive(Debug, Eq)
pub struct BindingMap[K] {
  /// Each binding, in binding order, as a reference into `slots`.
  priv order : ReadOnlyArray[BindingRef]
  /// Each bound key once, in the order of its first binding, with its
  /// targets in binding order: key `i` is slot `i`.
  priv slots : SlotTable[K]
  /// The default each slot's first target captured, in score units.
  priv defaults : ReadOnlyArray[Double?]
}

///|
pub extend BindingMap with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend BindingMap with Eq::{not_equal, equal}

///|
/// Each bound key once, in the order of its first binding. Allocates nothing.
pub fn[K] BindingMap::keys(self : BindingMap[K]) -> ReadOnlyArray[K] {
  self.slots.keys
}

///|
pub fn[K] BindingMap::in_order(
  self : BindingMap[K],
) -> ReadOnlyArray[(K, BoundTarget)] {
  ReadOnlyArray::makei(self.order.length(), index => {
    let binding = self.order[index]
    (
      self.slots.keys[binding.slot],
      self.slots.rows[binding.slot].unwrap().bound_at(binding.target),
    )
  })
}

///|
/// Number of validated bindings in this map.
pub fn[K] BindingMap::length(self : BindingMap[K]) -> Int32 {
  self.order.length()
}

///|
/// Typed zero-cost handle addressing a numeric parameter or value key `K`.
/// Resolve it once with `Patch::control` (or `PatchRuntime::control`).
#derive(Debug, Eq)
#valtype
#warnings("-unused_type_variable")
pub struct ParamHandle[K] {
  priv index : Int32
}

///|
pub extend ParamHandle with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ParamHandle with Eq::{not_equal, equal}

///|
/// Typed zero-cost handle addressing an envelope gate key `K`.
/// Resolve it once with `Patch::gate_control` (or `PatchRuntime::gate_control`). Gate handles only accept `Bool` (`set_gate`,
/// `gate_on`, `gate_off`), making invalid gate values unrepresentable.
#derive(Debug, Eq)
#valtype
#warnings("-unused_type_variable")
pub struct GateHandle[K] {
  priv index : Int32
}

///|
pub extend GateHandle with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GateHandle with Eq::{not_equal, equal}

///|
/// An analyzed graph and the control bindings validated against it.
priv struct BoundTemplate[K] {
  graph : AnalyzedGraph
  bindings : BindingMap[K]
}

///|
/// Index-addressed control binding produced directly by `PatchBuilder`,
/// bypassing string node names and name lookups.
priv enum IndexedTarget {
  Param(
    position~ : Int32,
    param~ : NodeParam,
    unit~ : ControlUnit,
    scale~ : Double,
  )
  Gate(position~ : Int32)
}

///|
priv struct IndexedBinding[K] {
  key : K
  target : IndexedTarget
}

///|
priv enum RowBuilder {
  Numeric(Array[ParamBinding])
  Gate(Array[GateTarget])
}

///|
fn RowBuilder::length(self : RowBuilder) -> Int32 {
  match self {
    Numeric(targets) => targets.length()
    Gate(targets) => targets.length()
  }
}

///|
fn RowBuilder::freeze(self : RowBuilder) -> SlotRow {
  match self {
    Numeric(targets) => Numeric(ReadOnlyArray::from_array(targets))
    Gate(targets) => Gate(ReadOnlyArray::from_array(targets))
  }
}

///|
/// Validate index-addressed `bindings` against `graph` directly without string
/// name lookups. Because `PatchBuilder` only constructs valid `(node, param)`
/// pairs and binds each node parameter or envelope gate at most once, invalid
/// param-for-node and duplicate param/gate bindings are unrepresentable.
fn[K : Eq] BoundTemplate::of(
  graph : AnalyzedGraph,
  bindings : Array[IndexedBinding[K]],
) -> BoundTemplate[K] raise PatchError {
  let order : Array[BindingRef] = []
  let keys : Array[K] = []
  let rows : Array[RowBuilder] = []
  let defaults : Array[Double?] = []
  let raw = graph.raw()
  for i, binding in bindings {
    let slot = match keys.search(binding.key) {
      Some(slot) => slot
      None => keys.length()
    }
    let reference : BindingRef = {
      slot,
      target: if slot < rows.length() {
        rows[slot].length()
      } else {
        0
      },
    }
    match binding.target {
      Gate(position~) => {
        let node = raw.authoring_index(position)
        guard raw.live_position(position) is Some(live) else {
          raise OrphanBinding(binding=i, node~)
        }
        let target : GateTarget = { live, node, }
        if slot < rows.length() {
          match rows[slot] {
            Gate(targets) => targets.push(target)
            Numeric(_) => raise MixedGateAndParamBinding(binding=i)
          }
        } else {
          keys.push(binding.key)
          rows.push(Gate([target]))
          defaults.push(Some(0.0))
        }
      }
      Param(position~, param~, unit~, scale~) => {
        if scale == 0.0 || scale.is_nan() || scale.is_inf() {
          raise InvalidScale(binding=i)
        }
        let node = raw.authoring_index(position)
        let template_node = raw.node_at(position)
        // Construction invariant: PatchBuilder only binds params owned by this node.
        let domain = @model.param_domain(template_node, param).unwrap()
        guard raw.live_position(position) is Some(live) else {
          raise OrphanBinding(binding=i, node~)
        }
        let value = @model.param_value(template_node, param).unwrap()
        let score = unit.invert(value / scale)
        let default = if param is (Value | Gain | Threshold) {
          let replay = unit.convert(score) * scale
          if score.is_finite() &&
            domain.contains_at_some_rate(replay) &&
            Float::from_double(replay).reinterpret_as_int() ==
            Float::from_double(value).reinterpret_as_int() {
            Some(score)
          } else {
            None
          }
        } else {
          Some(score)
        }
        let target : ParamBinding = {
          target: { raw: { live, node, param, domain, }, },
          unit,
          scale,
        }
        if slot < rows.length() {
          match rows[slot] {
            Numeric(targets) => targets.push(target)
            Gate(_) => raise MixedGateAndParamBinding(binding=i)
          }
        } else {
          keys.push(binding.key)
          rows.push(Numeric([target]))
          defaults.push(default)
        }
      }
    }
    order.push(reference)
  }
  {
    graph,
    bindings: {
      order: ReadOnlyArray::from_array(order),
      slots: {
        keys: ReadOnlyArray::from_array(keys),
        rows: ReadOnlyArray::from_array(rows.map(row => Some(row.freeze()))),
      },
      defaults: ReadOnlyArray::from_array(defaults),
    },
  }
}

///|
/// The numeric control handle of `key`, or `None` when unbound or a gate key.
fn[K : Eq] BoundTemplate::control(
  self : BoundTemplate[K],
  key : K,
) -> ParamHandle[K]? {
  self.bindings.slots.param_handle(key)
}

///|
/// The gate control handle of `key`, or `None` when unbound or not a gate key.
fn[K : Eq] BoundTemplate::gate_control(
  self : BoundTemplate[K],
  key : K,
) -> GateHandle[K]? {
  self.bindings.slots.gate_handle(key)
}

///|
/// The numeric handle of `key`, or `None` when unbound or a gate key.
fn[K : Eq] SlotTable::param_handle(
  self : SlotTable[K],
  key : K,
) -> ParamHandle[K]? {
  guard self.index_of(key) is Some(index) else { return None }
  guard self.rows[index] is Some(Numeric(_)) else { return None }
  Some({ index, })
}

///|
/// The gate handle of `key`, or `None` when unbound or not a gate key.
fn[K : Eq] SlotTable::gate_handle(
  self : SlotTable[K],
  key : K,
) -> GateHandle[K]? {
  guard self.index_of(key) is Some(index) else { return None }
  guard self.rows[index] is Some(Gate(_)) else { return None }
  Some({ index, })
}

///|
/// These targets under the slots of `keys`: slot `i` sets what these slots
/// set for `keys[i]`, or nothing. Itself when the keys are the same.
fn[K : Eq] SlotTable::rekey(
  self : SlotTable[K],
  keys : ReadOnlyArray[K],
) -> SlotTable[K] {
  if self.keys == keys {
    return self
  }
  let rows = Array::makei(keys.length(), slot => {
    match self.index_of(keys[slot]) {
      Some(index) => self.rows[index]
      None => None
    }
  })
  { keys, rows: ReadOnlyArray::from_array(rows), }
}

///|
fn[K] BoundTemplate::graph(self : BoundTemplate[K]) -> AnalyzedGraph {
  self.graph
}

///|
fn[K] BoundTemplate::bindings(self : BoundTemplate[K]) -> BindingMap[K] {
  self.bindings
}

///|
/// The slot of `key`, or `None` when these slots set nothing for it.
/// Allocates nothing.
fn[K : Eq] SlotTable::index_of(self : SlotTable[K], key : K) -> Int32? {
  for index in 0..<self.keys.length() {
    if self.keys[index] == key {
      return if self.rows[index] is Some(_) { Some(index) } else { None }
    }
  }
  None
}

///|
/// The targets of `key`, in binding order; `None` when `key` is unbound.
pub fn[K : Eq] BindingMap::bindings(
  self : BindingMap[K],
  key : K,
) -> ReadOnlyArray[BoundTarget]? {
  match self.slots.index_of(key) {
    Some(index) => self.slots.rows[index].map(row => row.to_bound_array())
    None => None
  }
}

///|
pub impl[K : Debug] Show for BindingMap[K] with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend BindingMap with Show::{to_string, output}

///|
/// The primary target's default in score units, if available.
pub fn[K : Eq] BindingMap::default_value(
  self : BindingMap[K],
  key : K,
) -> Double? {
  match self.slots.index_of(key) {
    Some(index) => self.defaults[index]
    None => None
  }
}
