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
/// What a bound key sets. A graph parameter takes the score value through
/// `unit`, times `scale`, so one key can drive several parameters at fixed
/// ratios: a detuned oscillator takes the pitch in Hz at scale
/// 2^(cents / 1200) (ADR-0038). A gate opens its envelope at 1 and closes it
/// at 0. A cell is a named value the graph's owner keeps beside the graph
/// and reads itself.
#derive(Debug, Eq)
pub(all) enum ControlTarget {
  Param(
    node~ : String,
    param~ : NodeParam,
    unit~ : ControlUnit,
    scale~ : Double,
  )
  Gate(node~ : String)
  Value(name~ : String, min~ : Double, max~ : Double, default~ : Double)
}

///|
pub extend ControlTarget with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlTarget with Eq::{not_equal, equal}

///|
/// `key` driving `target`. A key may bind several targets.
#derive(Debug, Eq)
pub struct Binding[K] {
  key : K
  target : ControlTarget
}

///|
pub extend Binding with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Binding with Eq::{not_equal, equal}

///|
pub fn[K] Binding::Binding(key~ : K, target~ : ControlTarget) -> Binding[K] {
  { key, target, }
}

///|
/// Bind `key` to parameter `param` of the node named `node`; `unit` converts
/// score values to the parameter's unit, and `scale` multiplies the result.
pub fn[K] Binding::param(
  key~ : K,
  node~ : String,
  param~ : NodeParam,
  unit~ : ControlUnit = Linear,
  scale~ : Double = 1.0,
) -> Binding[K] {
  { key, target: Param(node~, param~, unit~, scale~), }
}

///|
/// Bind `key` to the cell named `name`.
pub fn[K] Binding::value(
  key~ : K,
  name~ : String,
  min~ : Double,
  max~ : Double,
  default~ : Double,
) -> Binding[K] {
  { key, target: Value(name~, min~, max~, default~), }
}

///|
/// Bind `key` to the gate of the envelope named `node`.
pub fn[K] Binding::gate(key~ : K, node~ : String) -> Binding[K] {
  { key, target: Gate(node~), }
}

///|
/// Why `BoundTemplate::of` rejects a binding. An `Int32` is the index of the
/// offending binding in the bindings it was given.

///|
/// The gate of a live envelope, resolved once against an analyzed template.
#derive(Debug, Eq)
pub struct GateTarget {
  priv live : Int32
  priv name : String
}

///|
pub extend GateTarget with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GateTarget with Eq::{not_equal, equal}

///|
/// The name of the target's envelope.
pub fn GateTarget::node(self : GateTarget) -> String {
  self.name
}

///|
/// A cell of the graphs compiled from one template, which `Dsp::cell` reads.
/// Resolve it once with `BoundTemplate::cell`; passing it constructs nothing.
#derive(Debug, Eq)
#valtype
pub struct ValueRef {
  priv index : Int32
}

///|
pub extend ValueRef with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ValueRef with Eq::{not_equal, equal}

///|
/// What a validated binding sets: a graph parameter of the template the map
/// was built against, through `unit` and times `scale`, an envelope's gate,
/// or the cell named `name`, from `least` to `greatest`.
#derive(Debug, Eq)
pub(all) enum BoundTarget {
  Param(ParamTarget, unit~ : ControlUnit, scale~ : Double)
  Gate(GateTarget)
  Value(ValueRef, name~ : String, min~ : Double, max~ : Double)
}

///|
pub extend BoundTarget with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend BoundTarget with Eq::{not_equal, equal}

///|
/// Slots naming the targets of one template's graphs: slot `i` is the key
/// `keys[i]`, and sets the targets of row `i`, or nothing when the template
/// does not bind that key.
#derive(Debug, Eq)
priv struct SlotTable[K] {
  keys : ReadOnlyArray[K]
  rows : ReadOnlyArray[ReadOnlyArray[BoundTarget]?]
}

///|
/// The targets of `slot`, or `None` when it names no row or one without
/// targets.
fn[K] SlotTable::row(
  self : SlotTable[K],
  slot : Int32,
) -> ReadOnlyArray[BoundTarget]? {
  if slot >= 0 && slot < self.rows.length() {
    self.rows[slot]
  } else {
    None
  }
}

///|
/// Where a binding's target lives in its map's table: target `target` of
/// slot `slot`'s row.
#derive(Debug, Eq)
priv struct BindingRef {
  slot : Int32
  target : Int32
}

///|
/// A cell of a template: its name, its range and the value it starts at.
#derive(Debug, Eq)
priv struct CellSpec {
  name : String
  least : Double
  greatest : Double
  initial : Double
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
  /// Each cell once, in the order of its first binding: cell `i` is the
  /// `ValueRef` of index `i`.
  priv cells : ReadOnlyArray[CellSpec]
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
      self.slots.rows[binding.slot].unwrap()[binding.target],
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
/// Resolve it once with `Patch::control` (or `AudioPatch::control` /
/// `LivePatch::control`).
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
/// Resolve it once with `Patch::gate_control` (or `AudioPatch::gate_control` /
/// `LivePatch::gate_control`). Gate handles only accept `Bool` (`set_gate`,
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
  Value(name~ : String, min~ : Double, max~ : Double, default~ : Double)
}

///|
priv struct IndexedBinding[K] {
  key : K
  target : IndexedTarget
}

///|
/// Validate index-addressed `bindings` against `graph` directly without string
/// name lookups.
fn[K : Eq] BoundTemplate::of_indexed(
  graph : AnalyzedGraph,
  bindings : Array[IndexedBinding[K]],
) -> BoundTemplate[K] raise PatchError {
  let order : Array[BindingRef] = []
  let keys : Array[K] = []
  let rows : Array[Array[BoundTarget]] = []
  let defaults : Array[Double?] = []
  let cells : Array[CellSpec] = []
  let raw = graph.raw()
  let names = raw.names()
  for i, binding in bindings {
    for j in 0..<i {
      let earlier = bindings[j]
      guard earlier.key == binding.key else { continue }
      match (earlier.target, binding.target) {
        (
          Param(position~, param~, ..),
          Param(position=other_pos, param=other_param, ..),
        ) if position == other_pos && param == other_param =>
          raise DuplicateParamBinding(i, names[position], param)
        (Gate(position~), Gate(position=other_pos)) if position == other_pos =>
          raise DuplicateGateBinding(i, names[position])
        (Value(name~, ..), Value(name=other_name, ..)) if name == other_name =>
          raise DuplicateValueBinding(i, name)
        _ => ()
      }
    }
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
    let (target, default) : (BoundTarget, Double?) = match binding.target {
      Value(name~, min~, max~, default~) => {
        guard min <= max && min <= default && default <= max else {
          raise InvalidValueRange(i, name)
        }
        let index = match cells.search_by(cell => cell.name == name) {
          Some(index) => {
            let cell = cells[index]
            guard cell.least == min &&
              cell.greatest == max &&
              cell.initial == default else {
              raise InvalidValueRange(i, name)
            }
            index
          }
          None => {
            cells.push({ name, least: min, greatest: max, initial: default, })
            cells.length() - 1
          }
        }
        (Value({ index, }, name~, min~, max~), Some(default))
      }
      Gate(position~) => {
        let node = names[position]
        guard raw.live_position(position) is Some(live) else {
          raise OrphanBinding(i, node)
        }
        (Gate({ live, name: node, }), Some(0.0))
      }
      Param(position~, param~, unit~, scale~) => {
        if scale == 0.0 || scale.is_nan() || scale.is_inf() {
          raise InvalidScale(i)
        }
        let node = names[position]
        let template_node = raw.node_at(position)
        guard @model.param_domain(template_node, param) is Some(domain) else {
          raise InvalidParamForNode(i, node, param)
        }
        guard raw.live_position(position) is Some(live) else {
          raise OrphanBinding(i, node)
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
        (
          Param({ raw: { live, name: node, param, domain, }, }, unit~, scale~),
          default,
        )
      }
    }
    order.push(reference)
    if slot < rows.length() {
      if (rows[slot][0] is Gate(_)) != (target is Gate(_)) {
        raise MixedGateAndParamBinding(i)
      }
      rows[slot].push(target)
    } else {
      keys.push(binding.key)
      rows.push([target])
      defaults.push(default)
    }
  }
  {
    graph,
    bindings: {
      order: ReadOnlyArray::from_array(order),
      slots: {
        keys: ReadOnlyArray::from_array(keys),
        rows: ReadOnlyArray::from_array(
          rows.map(row => Some(ReadOnlyArray::from_array(row))),
        ),
      },
      defaults: ReadOnlyArray::from_array(defaults),
      cells: ReadOnlyArray::from_array(cells),
    },
  }
}

///|
/// Validate `bindings` against `graph`, raising on the first invalid one.
fn[K : Eq] BoundTemplate::of(
  graph : AnalyzedGraph,
  bindings : Array[Binding[K]],
) -> BoundTemplate[K] raise PatchError {
  let order : Array[BindingRef] = []
  let keys : Array[K] = []
  let rows : Array[Array[BoundTarget]] = []
  let defaults : Array[Double?] = []
  let cells : Array[CellSpec] = []
  for i, binding in bindings {
    for j in 0..<i {
      let earlier = bindings[j]
      guard earlier.key == binding.key else { continue }
      match (earlier.target, binding.target) {
        (Param(node~, param~, ..), Param(node=other_node, param=other_param, ..)
        ) if node == other_node && param == other_param =>
          raise DuplicateParamBinding(i, node, param)
        (Gate(node~), Gate(node=other_node)) if node == other_node =>
          raise DuplicateGateBinding(i, node)
        (Value(name~, ..), Value(name=other_name, ..)) if name == other_name =>
          raise DuplicateValueBinding(i, name)
        _ => ()
      }
    }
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
    let (target, default) : (BoundTarget, Double?) = match binding.target {
      Value(name~, min~, max~, default~) => {
        // `NaN` fails every comparison, so no bound or initial value is NaN.
        guard min <= max && min <= default && default <= max else {
          raise InvalidValueRange(i, name)
        }
        let index = match cells.search_by(cell => cell.name == name) {
          Some(index) => {
            let cell = cells[index]
            guard cell.least == min &&
              cell.greatest == max &&
              cell.initial == default else {
              raise InvalidValueRange(i, name)
            }
            index
          }
          None => {
            cells.push({ name, least: min, greatest: max, initial: default, })
            cells.length() - 1
          }
        }
        (Value({ index, }, name~, min~, max~), Some(default))
      }
      Gate(node~) => {
        guard graph.raw().position(node) is Some(position) else {
          raise PatchError::UnknownNode(i, node)
        }
        guard graph.raw().node_at(position).kind() is Adsr else {
          raise InvalidGateNode(i, node)
        }
        guard graph.raw().live_position(position) is Some(live) else {
          raise OrphanBinding(i, node)
        }
        (Gate({ live, name: node, }), Some(0.0))
      }
      Param(node~, param~, unit~, scale~) => {
        if scale == 0.0 || scale.is_nan() || scale.is_inf() {
          raise InvalidScale(i)
        }
        guard graph.raw().position(node) is Some(position) else {
          raise PatchError::UnknownNode(i, node)
        }
        let template_node = graph.raw().node_at(position)
        guard @model.param_domain(template_node, param) is Some(domain) else {
          raise InvalidParamForNode(i, node, param)
        }
        guard graph.raw().live_position(position) is Some(live) else {
          raise OrphanBinding(i, node)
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
        (
          Param({ raw: { live, name: node, param, domain, }, }, unit~, scale~),
          default,
        )
      }
    }
    order.push(reference)
    if slot < rows.length() {
      if (rows[slot][0] is Gate(_)) != (target is Gate(_)) {
        raise MixedGateAndParamBinding(i)
      }
      rows[slot].push(target)
    } else {
      keys.push(binding.key)
      rows.push([target])
      defaults.push(default)
    }
  }
  {
    graph,
    bindings: {
      order: ReadOnlyArray::from_array(order),
      slots: {
        keys: ReadOnlyArray::from_array(keys),
        rows: ReadOnlyArray::from_array(
          rows.map(row => Some(ReadOnlyArray::from_array(row))),
        ),
      },
      defaults: ReadOnlyArray::from_array(defaults),
      cells: ReadOnlyArray::from_array(cells),
    },
  }
}

///|
fn[K] BoundTemplate::value(self : BoundTemplate[K], name : String) -> ValueRef? {
  let cells = self.bindings.cells
  for index in 0..<cells.length() {
    if cells[index].name == name {
      return Some({ index, })
    }
  }
  None
}

///|
/// Whether `graph` takes numeric `value` for this non-gate target.
fn BoundTarget::accepts_numeric(
  self : BoundTarget,
  graph : @runtime.CompiledGraph,
  value : Double,
) -> Bool {
  match self {
    Param(target, unit~, scale~) =>
      graph.param_accepts(target.raw, unit.convert(value) * scale)
    Value(_, min~, max~, ..) => value >= min && value <= max
    Gate(_) => false
  }
}

///|
/// Set numeric `value`, which `accepts_numeric` took, in `graph` or its `cells`.
fn BoundTarget::apply_numeric(
  self : BoundTarget,
  graph : @runtime.CompiledGraph,
  cells : FixedArray[Double],
  value : Double,
) -> Unit {
  match self {
    Param(target, unit~, scale~) =>
      graph.assign(target.raw, unit.convert(value) * scale)
    Value(cell, ..) => cells[cell.index] = value
    Gate(_) => ()
  }
}

///|
/// Set a gate target open (`true`) or closed (`false`).
fn BoundTarget::apply_gate(
  self : BoundTarget,
  graph : @runtime.CompiledGraph,
  open : Bool,
) -> Unit {
  if self is Gate(gate) {
    graph.gate(gate.live, open)
  }
}

///|
/// Each cell's initial value, by cell index: a new graph's cells.
fn[K] BindingMap::initial_cells(self : BindingMap[K]) -> FixedArray[Double] {
  FixedArray::makei(self.cells.length(), index => self.cells[index].initial)
}

///|
/// Give `cells` their initial values.
fn[K] BindingMap::reset_cells(
  self : BindingMap[K],
  cells : FixedArray[Double],
) -> Unit {
  for index in 0..<self.cells.length() {
    cells[index] = self.cells[index].initial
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
/// Whether `row` is a gate row (every row is non-empty and homogeneous).
fn row_is_gate(row : ReadOnlyArray[BoundTarget]) -> Bool {
  row[0] is Gate(_)
}

///|
/// The numeric handle of `key`, or `None` when unbound or a gate key.
fn[K : Eq] SlotTable::param_handle(
  self : SlotTable[K],
  key : K,
) -> ParamHandle[K]? {
  guard self.index_of(key) is Some(index) else { return None }
  guard self.rows[index] is Some(row) && !row_is_gate(row) else { return None }
  Some({ index, })
}

///|
/// The gate handle of `key`, or `None` when unbound or not a gate key.
fn[K : Eq] SlotTable::gate_handle(
  self : SlotTable[K],
  key : K,
) -> GateHandle[K]? {
  guard self.index_of(key) is Some(index) else { return None }
  guard self.rows[index] is Some(row) && row_is_gate(row) else { return None }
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
/// Allocates nothing.
pub fn[K : Eq] BindingMap::bindings(
  self : BindingMap[K],
  key : K,
) -> ReadOnlyArray[BoundTarget]? {
  match self.slots.index_of(key) {
    Some(index) => self.slots.rows[index]
    None => None
  }
}

///|
pub impl[K : Debug] Show for Binding[K] with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend Binding with Show::{to_string, output}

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
