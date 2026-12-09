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
fn ControlUnit::signal_default(
  self : ControlUnit,
  value : Double,
  scale : Double,
) -> Double? {
  let prepared = Float::from_double(value)
  let replays = score => {
    @dsp.is_finite(score) &&
    Float::from_double(self.convert(score) * scale).reinterpret_as_int() ==
    prepared.reinterpret_as_int()
  }
  let authored = self.invert(value / scale)
  if replays(authored) {
    return Some(authored)
  }
  let center = self.invert(prepared.to_double() / scale)
  if replays(center) {
    return Some(center)
  }
  let bits = authored.reinterpret_as_uint64()
  for neighbor_bits in [bits + 1UL, bits - 1UL] {
    let neighbor = neighbor_bits.reinterpret_as_double()
    if replays(neighbor) {
      return Some(neighbor)
    }
  }
  None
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
  Graph(
    node~ : String,
    param~ : GraphParam,
    unit~ : ControlUnit,
    scale~ : Double,
  )
  Gate(node~ : String)
  Cell(name~ : String, least~ : Double, greatest~ : Double, initial~ : Double)
}

///|
pub extend ControlTarget with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlTarget with Eq::{not_equal, equal}

///|
/// `key` driving `target`. A key may bind several targets.
#derive(Debug, Eq)
pub struct ControlBinding[K] {
  key : K
  target : ControlTarget
}

///|
pub extend ControlBinding with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlBinding with Eq::{not_equal, equal}

///|
pub fn[K] ControlBinding::ControlBinding(
  key~ : K,
  target~ : ControlTarget,
) -> ControlBinding[K] {
  { key, target, }
}

///|
/// Bind `key` to parameter `param` of the node named `node`; `unit` converts
/// score values to the parameter's unit, and `scale` multiplies the result.
pub fn[K] ControlBinding::graph(
  key~ : K,
  node~ : String,
  param~ : GraphParam,
  unit~ : ControlUnit = Linear,
  scale~ : Double = 1.0,
) -> ControlBinding[K] {
  { key, target: Graph(node~, param~, unit~, scale~), }
}

///|
/// Bind `key` to the cell named `name`.
pub fn[K] ControlBinding::cell(
  key~ : K,
  name~ : String,
  least~ : Double,
  greatest~ : Double,
  initial~ : Double,
) -> ControlBinding[K] {
  { key, target: Cell(name~, least~, greatest~, initial~), }
}

///|
/// Bind `key` to the gate of the envelope named `node`.
pub fn[K] ControlBinding::gate(key~ : K, node~ : String) -> ControlBinding[K] {
  { key, target: Gate(node~), }
}

///|
/// Why `BoundTemplate::of` rejects a binding. An `Int32` is the index of the
/// offending binding in the bindings it was given.
#derive(Debug, Eq)
pub(all) suberror ControlBindingError {
  UnknownNode(Int32, String)
  InvalidParamForNode(Int32, String, GraphParam)
  /// The binding binds a graph parameter an earlier binding of its key binds.
  DuplicateGraphBinding(Int32, String, GraphParam)
  DuplicateCellBinding(Int32, String)
  InvalidCellRange(Int32, String)
  /// The binding's scale on a graph parameter is zero or not finite.
  InvalidScale(Int32)
  /// The binding targets a node that optimization eliminated.
  OrphanBinding(Int32, String)
  /// The binding gates a node that is not an envelope.
  InvalidGateNode(Int32, String)
  /// The binding gates an envelope an earlier binding of its key gates.
  DuplicateGateBinding(Int32, String)
}

///|
pub extend ControlBindingError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlBindingError with Eq::{not_equal, equal}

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
pub struct CellRef {
  priv index : Int32
}

///|
pub extend CellRef with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend CellRef with Eq::{not_equal, equal}

///|
/// What a validated binding sets: a graph parameter of the template the map
/// was built against, through `unit` and times `scale`, an envelope's gate,
/// or the cell named `name`, from `least` to `greatest`.
#derive(Debug, Eq)
pub(all) enum BoundTarget {
  Graph(ParamTarget, unit~ : ControlUnit, scale~ : Double)
  Gate(GateTarget)
  Cell(CellRef, name~ : String, least~ : Double, greatest~ : Double)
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
pub struct ControlBindingMap[K] {
  /// Each binding, in binding order, as a reference into `slots`.
  priv order : ReadOnlyArray[BindingRef]
  /// Each bound key once, in the order of its first binding, with its
  /// targets in binding order: key `i` is slot `i`.
  priv slots : SlotTable[K]
  /// The default each slot's first target captured, in score units.
  priv defaults : ReadOnlyArray[Double?]
  /// Each cell once, in the order of its first binding: cell `i` is the
  /// `CellRef` of index `i`.
  priv cells : ReadOnlyArray[CellSpec]
}

///|
pub extend ControlBindingMap with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlBindingMap with Eq::{not_equal, equal}

///|
/// Each bound key once, in the order of its first binding. Allocates nothing.
pub fn[K] ControlBindingMap::keys(
  self : ControlBindingMap[K],
) -> ReadOnlyArray[K] {
  self.slots.keys
}

///|
pub fn[K] ControlBindingMap::in_order(
  self : ControlBindingMap[K],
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
pub fn[K] ControlBindingMap::length(self : ControlBindingMap[K]) -> Int32 {
  self.order.length()
}

///|
/// The index of a bound key: what a staged write names instead of the key.
/// Resolve it once with `BoundTemplate::slot`; it addresses the graphs
/// compiled from that template. Passing it constructs nothing.
#derive(Debug, Eq)
#valtype
pub struct ControlSlot {
  priv index : Int32
}

///|
pub extend ControlSlot with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlSlot with Eq::{not_equal, equal}

///|
/// An analyzed graph and the control bindings validated against it.
pub struct BoundTemplate[K] {
  priv graph : AnalyzedGraph
  priv bindings : ControlBindingMap[K]
}

///|
/// Validate `bindings` against `graph`, raising on the first invalid one.
pub fn[K : Eq] BoundTemplate::of(
  graph : AnalyzedGraph,
  bindings : Array[ControlBinding[K]],
) -> BoundTemplate[K] raise ControlBindingError {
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
        (Graph(node~, param~, ..), Graph(node=other_node, param=other_param, ..)
        ) if node == other_node && param == other_param =>
          raise DuplicateGraphBinding(i, node, param)
        (Gate(node~), Gate(node=other_node)) if node == other_node =>
          raise DuplicateGateBinding(i, node)
        (Cell(name~, ..), Cell(name=other_name, ..)) if name == other_name =>
          raise DuplicateCellBinding(i, name)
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
      Cell(name~, least~, greatest~, initial~) => {
        // `NaN` fails every comparison, so no bound or initial value is NaN.
        guard least <= greatest && least <= initial && initial <= greatest else {
          raise InvalidCellRange(i, name)
        }
        let index = match cells.search_by(cell => cell.name == name) {
          Some(index) => {
            let cell = cells[index]
            guard cell.least == least &&
              cell.greatest == greatest &&
              cell.initial == initial else {
              raise InvalidCellRange(i, name)
            }
            index
          }
          None => {
            cells.push({ name, least, greatest, initial, })
            cells.length() - 1
          }
        }
        (Cell({ index, }, name~, least~, greatest~), Some(initial))
      }
      Gate(node~) => {
        guard graph.raw().position(node) is Some(position) else {
          raise ControlBindingError::UnknownNode(i, node)
        }
        guard graph.raw().node_at(position).kind() is Adsr else {
          raise InvalidGateNode(i, node)
        }
        guard graph.raw().live_position(position) is Some(live) else {
          raise OrphanBinding(i, node)
        }
        (Gate({ live, name: node, }), Some(0.0))
      }
      Graph(node~, param~, unit~, scale~) => {
        if scale == 0.0 || scale.is_nan() || scale.is_inf() {
          raise InvalidScale(i)
        }
        guard graph.raw().position(node) is Some(position) else {
          raise ControlBindingError::UnknownNode(i, node)
        }
        let template_node = graph.raw().node_at(position)
        guard @model.param_domain(template_node, param) is Some(domain) else {
          raise InvalidParamForNode(i, node, param)
        }
        guard graph.raw().live_position(position) is Some(live) else {
          raise OrphanBinding(i, node)
        }
        let value = @model.param_value(template_node, param).unwrap()
        let default = if domain is FiniteSignal {
          unit.signal_default(value, scale)
        } else {
          Some(unit.invert(value / scale))
        }
        (
          Graph({ raw: { live, name: node, param, domain, }, }, unit~, scale~),
          default,
        )
      }
    }
    order.push(reference)
    if slot < rows.length() {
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
pub fn[K] BoundTemplate::cell(
  self : BoundTemplate[K],
  name : String,
) -> CellRef? {
  let cells = self.bindings.cells
  for index in 0..<cells.length() {
    if cells[index].name == name {
      return Some({ index, })
    }
  }
  None
}

///|
/// Whether `graph` takes `value` for this target.
fn BoundTarget::accepts(
  self : BoundTarget,
  graph : @runtime.CompiledGraph,
  value : Double,
) -> Bool {
  match self {
    Graph(target, unit~, scale~) =>
      graph.param_accepts(target.raw, unit.convert(value) * scale)
    Gate(_) => value == 0.0 || value == 1.0
    Cell(_, least~, greatest~, ..) => value >= least && value <= greatest
  }
}

///|
/// Set `value`, which `accepts` took, in `graph` or its `cells`: a gate
/// opens at 1 and closes at 0.
fn BoundTarget::apply(
  self : BoundTarget,
  graph : @runtime.CompiledGraph,
  cells : FixedArray[Double],
  value : Double,
) -> Unit {
  match self {
    Graph(target, unit~, scale~) =>
      graph.assign(target.raw, unit.convert(value) * scale)
    Gate(gate) => graph.gate(gate.live, value == 1.0)
    Cell(cell, ..) => cells[cell.index] = value
  }
}

///|
/// Each cell's initial value, by cell index: a new graph's cells.
fn[K] ControlBindingMap::initial_cells(
  self : ControlBindingMap[K],
) -> FixedArray[Double] {
  FixedArray::makei(self.cells.length(), index => self.cells[index].initial)
}

///|
/// Give `cells` their initial values.
fn[K] ControlBindingMap::reset_cells(
  self : ControlBindingMap[K],
  cells : FixedArray[Double],
) -> Unit {
  for index in 0..<self.cells.length() {
    cells[index] = self.cells[index].initial
  }
}

///|
/// The slot of `key`, or `None` when this template does not bind it.
pub fn[K : Eq] BoundTemplate::slot(
  self : BoundTemplate[K],
  key : K,
) -> ControlSlot? {
  self.bindings.slots.slot(key)
}

///|
/// The slot of `key`, or `None` when these slots set nothing for it.
fn[K : Eq] SlotTable::slot(self : SlotTable[K], key : K) -> ControlSlot? {
  match self.index_of(key) {
    Some(index) => Some({ index, })
    None => None
  }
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
pub fn[K] BoundTemplate::graph(self : BoundTemplate[K]) -> AnalyzedGraph {
  self.graph
}

///|
pub fn[K] BoundTemplate::bindings(
  self : BoundTemplate[K],
) -> ControlBindingMap[K] {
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
pub fn[K : Eq] ControlBindingMap::bindings(
  self : ControlBindingMap[K],
  key : K,
) -> ReadOnlyArray[BoundTarget]? {
  match self.slots.index_of(key) {
    Some(index) => self.slots.rows[index]
    None => None
  }
}

///|
pub impl[K : Debug] Show for ControlBinding[K] with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend ControlBinding with Show::{to_string, output}

///|
pub impl Show for ControlBindingError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend ControlBindingError with Show::{to_string, output}

///|
pub impl[K : Debug] Show for ControlBindingMap[K] with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend ControlBindingMap with Show::{to_string, output}

///|
/// The primary target's default in score units, if available.
pub fn[K : Eq] ControlBindingMap::default_value(
  self : ControlBindingMap[K],
  key : K,
) -> Double? {
  match self.slots.index_of(key) {
    Some(index) => self.defaults[index]
    None => None
  }
}
