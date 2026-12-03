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
    MidiToHz => 440.0 * @math.pow(2.0, (value - 69.0) / 12.0)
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
/// The value of the parameter's range nearest `value`: gain at least 0, pan
/// from -1 to 1, send from 0 to 1. `NaN` maps to the lowest value.
pub fn VoiceParam::project(self : VoiceParam, value : Double) -> Double {
  let (lower, upper) = match self {
    Gain => (0.0, 1.7976931348623157e308)
    Pan => (-1.0, 1.0)
    Send => (0.0, 1.0)
  }
  if value > upper {
    upper
  } else if value >= lower {
    value
  } else {
    lower
  }
}

///|
/// What a bound key sets. A graph parameter takes the score value through
/// `unit`, times `scale`, so one key can drive several parameters at fixed
/// ratios: a detuned oscillator takes the pitch in Hz at scale
/// 2^(cents / 1200) (ADR-0038). A voice-frame parameter takes the score value
/// as it is.
#derive(Debug, Eq)
pub(all) enum ControlTarget {
  Graph(
    node~ : String,
    param~ : GraphParam,
    unit~ : ControlUnit,
    scale~ : Double,
  )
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
#derive(Debug, Eq)
pub(all) enum ControlBindingError[K] {
  UnknownNode(String)
  InvalidParamForNode(String, GraphParam)
  /// The key binds this graph parameter twice.
  DuplicateGraphBinding(K, String, GraphParam)
  /// The key binds this voice-frame parameter twice.
  DuplicateVoiceBinding(K, VoiceParam)
  /// The key's scale on a graph parameter is zero or not finite.
  InvalidScale(K)
  /// Binding (key, node) targets a template node that optimize_graph
  /// eliminated. Prevents silent set_param no-ops.
  OrphanBinding(K, String)
}

///|
pub extend ControlBindingError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlBindingError with Eq::{not_equal, equal}

///|
/// What a validated binding sets: a graph parameter of the template the map
/// was built against, through `unit` and times `scale`, or a voice-frame
/// parameter.
#derive(Debug, Eq)
pub(all) enum BoundTarget {
  Graph(ParamTarget, unit~ : ControlUnit, scale~ : Double)
  Voice(VoiceParam)
}

///|
pub extend BoundTarget with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend BoundTarget with Eq::{not_equal, equal}

///|
/// Proven-valid control bindings, validated against one AnalyzedGraph: each
/// graph target is a live node's settable param of that template. Only
/// `BoundTemplate::of` makes one.
#derive(Debug, Eq)
pub struct ControlBindingMap[K] {
  priv order : ReadOnlyArray[(K, BoundTarget)]
  /// Each bound key once, in the order of its first binding.
  priv keys : ReadOnlyArray[K]
  /// The targets of `keys[i]`, in binding order, and the default its first
  /// target captured, in score units.
  priv groups : ReadOnlyArray[ReadOnlyArray[BoundTarget]]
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
  self.keys
}

///|
/// Each binding's key and target, in binding order: the order a note's onset
/// writes them.
pub fn[K] ControlBindingMap::in_order(
  self : ControlBindingMap[K],
) -> ReadOnlyArray[(K, BoundTarget)] {
  self.order
}

///|
/// Number of validated bindings in this map.
pub fn[K] ControlBindingMap::length(self : ControlBindingMap[K]) -> Int32 {
  self.order.length()
}

///|
/// An analyzed graph and the control bindings validated against it.
pub struct BoundTemplate[K] {
  priv graph : AnalyzedGraph
  priv bindings : ControlBindingMap[K]
}

///|
/// Validate `bindings` against `graph`, failing on the first invalid one.
pub fn[K : Eq] BoundTemplate::of(
  graph : AnalyzedGraph,
  bindings : Array[ControlBinding[K]],
) -> Result[BoundTemplate[K], ControlBindingError[K]] {
  let order : Array[(K, BoundTarget)] = []
  let keys : Array[K] = []
  let groups : Array[Array[BoundTarget]] = []
  let defaults : Array[Double] = []
  for i, binding in bindings {
    for j in 0..<i {
      let earlier = bindings[j]
      guard earlier.key == binding.key else { continue }
      match (earlier.target, binding.target) {
        (Graph(node~, param~, ..), Graph(node=other_node, param=other_param, ..)
        ) if node == other_node && param == other_param =>
          return Err(DuplicateGraphBinding(binding.key, node, param))
        (Voice(param), Voice(other_param)) if param == other_param =>
          return Err(DuplicateVoiceBinding(binding.key, param))
        _ => ()
      }
    }
    let (target, default) : (BoundTarget, Double) = match binding.target {
      // A new voice starts with unit gain, centre pan, and no send.
      Voice(param) => (Voice(param), if param is Gain { 1.0 } else { 0.0 })
      Graph(node~, param~, unit~, scale~) => {
        if scale == 0.0 || scale.is_nan() || scale.is_inf() {
          return Err(InvalidScale(binding.key))
        }
        let raw = match graph.raw().param_target(node, param.to_model()) {
          Ok(raw) => raw
          Err(@template.ParamTargetError::UnknownNode) =>
            return Err(ControlBindingError::UnknownNode(node))
          Err(@template.ParamTargetError::ParamNotSettable) =>
            return Err(InvalidParamForNode(node, param))
          Err(@template.ParamTargetError::NodeEliminated) =>
            return Err(OrphanBinding(binding.key, node))
        }
        let value = @model.node_param(graph.raw().node_at(raw.node), raw.param).unwrap().val
        (Graph({ raw, }, unit~, scale~), unit.invert(value / scale))
      }
    }
    order.push((binding.key, target))
    match keys.search(binding.key) {
      Some(index) => groups[index].push(target)
      None => {
        keys.push(binding.key)
        groups.push([target])
        defaults.push(default)
      }
    }
  }
  Ok({
    graph,
    bindings: {
      order: ReadOnlyArray::from_array(order),
      keys: ReadOnlyArray::from_array(keys),
      groups: ReadOnlyArray::from_array(
        groups.map(group => ReadOnlyArray::from_array(group)),
      ),
      defaults: ReadOnlyArray::from_array(defaults),
    },
  })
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
/// Convert score controls to graph controls using the validated bindings.
/// Emits GraphControl::set_param, in parameter units and scaled, for each
/// graph binding whose key `value_of` gives a value, in binding order.
/// Missing keys are skipped; voice-frame bindings are ignored. The values are
/// not projected into their domains: a graph applying the batch checks them.
pub fn[K] ControlBindingMap::resolve_controls(
  self : ControlBindingMap[K],
  value_of : (K) -> Double?,
) -> Array[GraphControl] {
  let result : Array[GraphControl] = []
  for binding in self.order {
    match binding {
      (key, Graph(target, unit~, scale~)) =>
        if value_of(key) is Some(value) {
          result.push(
            GraphControl::set_param(
              target.node(),
              target.param(),
              unit.convert(value) * scale,
            ),
          )
        }
      _ => ()
    }
  }
  result
}

///|
/// The targets of `key`, in binding order; `None` when `key` is unbound.
/// Allocates nothing.
pub fn[K : Eq] ControlBindingMap::bindings(
  self : ControlBindingMap[K],
  key : K,
) -> ReadOnlyArray[BoundTarget]? {
  // WHY not `keys.search`: its `Int?` is a new object on wasm-gc, and this
  // runs at every note-on.
  for index in 0..<self.keys.length() {
    if self.keys[index] == key {
      return Some(self.groups[index])
    }
  }
  None
}

///|
pub impl[K : Debug] Show for ControlBinding[K] with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend ControlBinding with Show::{to_string, output}

///|
pub impl[K : Debug] Show for ControlBindingError[K] with fn output(self, logger) {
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
  for index in 0..<self.keys.length() {
    if self.keys[index] == key {
      return Some(self.defaults[index])
    }
  }
  None
}
