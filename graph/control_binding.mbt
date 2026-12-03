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
    MidiToHz => @runtime.midi_to_hz(value)
  }
}

///|
/// A target value back in score units.
fn ControlUnit::invert(self : ControlUnit, value : Double) -> Double {
  match self {
    Linear => value
    MidiToHz => 69.0 + 12.0 * @math.log2(value / 440.0)
  }
}

///|
/// A parameter every voice has outside its graph (ADR-0019 Decision 8).
/// The mix order is gain -> pan -> (dry, send).
#derive(Debug, Eq)
pub(all) enum VoiceParam {
  Gain
  Pan
  Send
}

///|
pub extend VoiceParam with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend VoiceParam with Eq::{not_equal, equal}

///|
/// Whether the parameter's range holds `value`: gain from 0 to the greatest
/// finite value, pan from -1 to 1, send from 0 to 1. `NaN` is in no range.
pub fn VoiceParam::admits(self : VoiceParam, value : Double) -> Bool {
  match self {
    Gain => value >= 0.0 && value <= 1.7976931348623157e308
    Pan => value >= -1.0 && value <= 1.0
    Send => value >= 0.0 && value <= 1.0
  }
}

///|
/// What a bound key sets. A graph parameter takes the score value through
/// `unit`, times `scale`, so one key can drive several parameters at fixed
/// ratios: a detuned oscillator takes the pitch in Hz at scale
/// 2^(cents / 1200) (ADR-0038). A gate opens its envelope at 1 and closes it
/// at 0. A voice-frame parameter takes the score value as it is.
#derive(Debug, Eq)
pub(all) enum ControlTarget {
  Graph(
    node~ : String,
    param~ : GraphParam,
    unit~ : ControlUnit,
    scale~ : Double,
  )
  Gate(node~ : String)
  Voice(VoiceParam)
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
/// Bind `key` to a voice-frame parameter, which every voice has whatever its
/// graph.
pub fn[K] ControlBinding::voice(
  key~ : K,
  param~ : VoiceParam,
) -> ControlBinding[K] {
  { key, target: Voice(param), }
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
  UnknownNode(String)
  InvalidParamForNode(String, GraphParam)
  /// The binding binds a graph parameter an earlier binding of its key binds.
  DuplicateGraphBinding(Int32, String, GraphParam)
  /// The binding binds a voice-frame parameter an earlier binding of its key
  /// binds.
  DuplicateVoiceBinding(Int32, VoiceParam)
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
  priv position : Int32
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
/// What a validated binding sets: a graph parameter of the template the map
/// was built against, through `unit` and times `scale`, an envelope's gate,
/// or a voice-frame parameter.
#derive(Debug, Eq)
pub(all) enum BoundTarget {
  Graph(ParamTarget, unit~ : ControlUnit, scale~ : Double)
  Gate(GateTarget)
  Voice(VoiceParam)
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
/// targets. Allocates nothing.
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
  priv defaults : ReadOnlyArray[Double]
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
/// Each binding's key and target, in binding order: the order a note's onset
/// writes them.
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
/// The target of `binding`. Allocates nothing.
fn[K] ControlBindingMap::target(
  self : ControlBindingMap[K],
  binding : BindingRef,
) -> BoundTarget {
  self.slots.rows[binding.slot].unwrap()[binding.target]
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
  let defaults : Array[Double] = []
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
        (Voice(param), Voice(other_param)) if param == other_param =>
          raise DuplicateVoiceBinding(i, param)
        _ => ()
      }
    }
    let (target, default) : (BoundTarget, Double) = match binding.target {
      // A new voice starts with unit gain, centre pan, and no send.
      Voice(param) => (Voice(param), if param is Gain { 1.0 } else { 0.0 })
      Gate(node~) => {
        let position = graph.raw().position(node)
        guard position >= 0 else {
          raise ControlBindingError::UnknownNode(node)
        }
        guard graph.raw().node_at(position).kind() is Adsr else {
          raise InvalidGateNode(i, node)
        }
        guard graph.raw().is_node_live(position) else {
          raise OrphanBinding(i, node)
        }
        (Gate({ position, name: node, }), 0.0)
      }
      Graph(node~, param~, unit~, scale~) => {
        if scale == 0.0 || scale.is_nan() || scale.is_inf() {
          raise InvalidScale(i)
        }
        let raw = match graph.raw().param_target(node, param.to_model()) {
          Ok(raw) => raw
          Err(@template.ParamTargetError::UnknownNode) =>
            raise ControlBindingError::UnknownNode(node)
          Err(@template.ParamTargetError::ParamNotSettable) =>
            raise InvalidParamForNode(node, param)
          Err(@template.ParamTargetError::NodeEliminated) =>
            raise OrphanBinding(i, node)
        }
        let value = @model.node_param(graph.raw().node_at(raw.node), raw.param).unwrap().val
        (Graph({ raw, }, unit~, scale~), unit.invert(value / scale))
      }
    }
    match keys.search(binding.key) {
      Some(slot) => {
        order.push({ slot, target: rows[slot].length(), })
        rows[slot].push(target)
      }
      None => {
        order.push({ slot: keys.length(), target: 0, })
        keys.push(binding.key)
        rows.push([target])
        defaults.push(default)
      }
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
    },
  }
}

///|
/// Whether `graph` takes `value` for this target: a parameter takes
/// `unit.convert(value) * scale` in its domain, a gate 0 or 1, a voice-frame
/// parameter a value in its range. Allocates nothing.
fn BoundTarget::accepts(
  self : BoundTarget,
  graph : @runtime.CompiledGraph,
  value : Double,
) -> Bool {
  match self {
    Graph(target, unit~, scale~) =>
      graph.param_accepts(target.raw, unit.convert(value) * scale)
    Gate(_) => value == 0.0 || value == 1.0
    Voice(param) => param.admits(value)
  }
}

///|
/// Set `value`, which `accepts` took, in `graph`: a gate opens at 1 and
/// closes at 0, and a voice-frame target sets nothing there. Allocates
/// nothing.
fn BoundTarget::apply(
  self : BoundTarget,
  graph : @runtime.CompiledGraph,
  value : Double,
) -> Unit {
  match self {
    Graph(target, unit~, scale~) =>
      graph.assign(target.raw, unit.convert(value) * scale)
    Gate(gate) => graph.gate(gate.position, value == 1.0)
    Voice(_) => ()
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
  let index = self.index_of(key)
  if index >= 0 {
    Some({ index, })
  } else {
    None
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
    self.row(self.index_of(keys[slot]))
  })
  { keys, rows: ReadOnlyArray::from_array(rows), }
}

///|
/// These targets under the slots of `keys`, without gates: slot `i` sets
/// what these slots set for `keys[i]` except its gates, or nothing when
/// these slots set nothing for it.
fn[K : Eq] SlotTable::values_by(
  self : SlotTable[K],
  keys : ReadOnlyArray[K],
) -> SlotTable[K] {
  let rows = Array::makei(keys.length(), slot => {
    self
    .row(self.index_of(keys[slot]))
    .map(row => {
      ReadOnlyArray::from_array(
        row.iter().filter(target => !(target is Gate(_))).collect(),
      )
    })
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
/// The slot of `key`, or -1 when these slots set nothing for it. Allocates
/// nothing.
fn[K : Eq] SlotTable::index_of(self : SlotTable[K], key : K) -> Int32 {
  // WHY not `keys.search`: its `Int?` is a new object on wasm-gc, and this
  // runs at every keyed write.
  for index in 0..<self.keys.length() {
    if self.keys[index] == key {
      return if self.rows[index] is Some(_) { index } else { -1 }
    }
  }
  -1
}

///|
/// The targets of `key`, in binding order; `None` when `key` is unbound.
/// Allocates nothing.
pub fn[K : Eq] ControlBindingMap::bindings(
  self : ControlBindingMap[K],
  key : K,
) -> ReadOnlyArray[BoundTarget]? {
  self.slots.row(self.slots.index_of(key))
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
/// Read the default captured when these bindings were validated, in score
/// units, from the key's first binding, its primary target.
pub fn[K : Eq] ControlBindingMap::default_value(
  self : ControlBindingMap[K],
  key : K,
) -> Double? {
  let index = self.slots.index_of(key)
  if index >= 0 {
    Some(self.defaults[index])
  } else {
    None
  }
}
