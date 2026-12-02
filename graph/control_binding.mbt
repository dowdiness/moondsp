///|
/// How a score value converts to the value its target takes.
#derive(Debug, Eq)
pub(all) enum ControlUnit {
  Linear
  /// MIDI note number to Hz.
  MidiToHz
  /// Seconds to milliseconds.
  SecondsToMs
}

///|
pub extend ControlUnit with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlUnit with Eq::{not_equal, equal}

///|
fn ControlUnit::to_model(self : ControlUnit) -> @binding.ControlUnit {
  match self {
    Linear => Linear
    MidiToHz => MidiToHz
    SecondsToMs => SecondsToMs
  }
}

///|
fn ControlUnit::from_model(unit : @binding.ControlUnit) -> ControlUnit {
  match unit {
    Linear => Linear
    MidiToHz => MidiToHz
    SecondsToMs => SecondsToMs
  }
}

///|
/// A score value in this unit, as its target takes it.
pub fn ControlUnit::convert(self : ControlUnit, value : Double) -> Double {
  self.to_model().convert(value)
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
fn VoiceParam::to_model(self : VoiceParam) -> @binding.VoiceParam {
  match self {
    Gain => Gain
    Pan => Pan
    Send => Send
  }
}

///|
fn VoiceParam::from_model(param : @binding.VoiceParam) -> VoiceParam {
  match param {
    Gain => Gain
    Pan => Pan
    Send => Send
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
    node~ : Int32,
    slot~ : GraphParamSlot,
    unit~ : ControlUnit,
    scale~ : Double,
  )
  Voice(VoiceParam)
}

///|
fn ControlTarget::to_model(self : ControlTarget) -> @binding.BindingTarget {
  match self {
    Graph(node~, slot~, unit~, scale~) =>
      Graph(node~, slot=slot.to_model(), unit=unit.to_model(), scale~)
    Voice(param) => Voice(param.to_model())
  }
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
#derive(Debug, Eq)
pub(all) enum ControlBindingError[K] {
  InvalidNodeIndex(Int32)
  InvalidSlotForNode(Int32, GraphParamSlot)
  /// The key binds this graph parameter twice.
  DuplicateGraphBinding(K, Int32, GraphParamSlot)
  /// The key binds this voice-frame parameter twice.
  DuplicateVoiceBinding(K, VoiceParam)
  /// The key's scale on a graph parameter is zero or not finite.
  InvalidScale(K)
  /// Binding (key, node_index) targets a template node that
  /// optimize_graph eliminated. Prevents silent set_param no-ops.
  OrphanBinding(K, Int32)
}

///|
pub extend ControlBindingError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlBindingError with Eq::{not_equal, equal}

///|
fn[K] control_binding_error_from_internal(
  error : @binding.ControlBindingError[K],
) -> ControlBindingError[K] {
  match error {
    @binding.ControlBindingError::InvalidNodeIndex(index) =>
      ControlBindingError::InvalidNodeIndex(index)
    @binding.ControlBindingError::InvalidSlotForNode(index, slot) =>
      ControlBindingError::InvalidSlotForNode(
        index,
        graph_param_slot_from_model(slot),
      )
    @binding.ControlBindingError::DuplicateGraphBinding(key, node, slot) =>
      ControlBindingError::DuplicateGraphBinding(
        key,
        node,
        graph_param_slot_from_model(slot),
      )
    @binding.ControlBindingError::DuplicateVoiceBinding(key, param) =>
      ControlBindingError::DuplicateVoiceBinding(
        key,
        VoiceParam::from_model(param),
      )
    @binding.ControlBindingError::InvalidScale(key) =>
      ControlBindingError::InvalidScale(key)
    @binding.ControlBindingError::OrphanBinding(key, index) =>
      ControlBindingError::OrphanBinding(key, index)
  }
}

///|
#derive(Debug)
pub struct ControlBindingBuilder[K] {
  priv raw : @binding.ControlBindingBuilder[K]
}

///|
pub extend ControlBindingBuilder with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn[K] ControlBindingBuilder::ControlBindingBuilder() -> ControlBindingBuilder[
  K,
] {
  { raw: @binding.ControlBindingBuilder(), }
}

///|
fn[K] ControlBindingBuilder::from_internal(
  raw : @binding.ControlBindingBuilder[K],
) -> ControlBindingBuilder[K] {
  { raw, }
}

///|
/// Bind `key` to a graph parameter; `unit` converts score values to the
/// parameter's unit, and `scale` multiplies the result. A key may bind
/// several targets. Mutates internal array, returns self for chaining.
pub fn[K] ControlBindingBuilder::bind(
  self : ControlBindingBuilder[K],
  key~ : K,
  node_index~ : Int32,
  slot~ : GraphParamSlot,
  unit~ : ControlUnit = Linear,
  scale~ : Double = 1.0,
) -> ControlBindingBuilder[K] {
  self.add({ key, target: Graph(node=node_index, slot~, unit~, scale~), })
}

///|
/// Add `binding`, whatever its target. Mutates internal array, returns self
/// for chaining.
pub fn[K] ControlBindingBuilder::add(
  self : ControlBindingBuilder[K],
  binding : ControlBinding[K],
) -> ControlBindingBuilder[K] {
  { raw: self.raw.bind(key=binding.key, target=binding.target.to_model()), }
}

///|
/// Bind `key` to a voice-frame parameter, which every voice has whatever its
/// graph. Mutates internal array, returns self for chaining.
pub fn[K] ControlBindingBuilder::bind_voice(
  self : ControlBindingBuilder[K],
  key~ : K,
  param~ : VoiceParam,
) -> ControlBindingBuilder[K] {
  self.add({ key, target: Voice(param), })
}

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
fn BoundTarget::from_internal(target : @binding.ValidTarget) -> BoundTarget {
  match target {
    Graph(raw, unit~, scale~) =>
      Graph({ raw, }, unit=ControlUnit::from_model(unit), scale~)
    Voice(param) => Voice(VoiceParam::from_model(param))
  }
}

///|
/// Proven-valid control bindings, validated against one AnalyzedGraph: each
/// graph target is a live node's settable slot of that template. Only
/// `ControlBindingBuilder::build` makes one; rebuild it for another template.
#derive(Debug, Eq)
pub struct ControlBindingMap[K] {
  /// Each binding's key and target, in binding order.
  priv order_keys : ReadOnlyArray[K]
  priv order : ReadOnlyArray[BoundTarget]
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
fn[K : Eq] ControlBindingMap::from_internal(
  raw : @binding.ControlBindingMap[K],
) -> ControlBindingMap[K] {
  let order_keys : Array[K] = []
  let order : Array[BoundTarget] = []
  let keys : Array[K] = []
  let groups : Array[Array[BoundTarget]] = []
  raw.each_binding((key, target) => {
    let target = BoundTarget::from_internal(target)
    order_keys.push(key)
    order.push(target)
    match keys.search(key) {
      Some(index) => groups[index].push(target)
      None => {
        keys.push(key)
        groups.push([target])
      }
    }
  })
  {
    order_keys: ReadOnlyArray::from_array(order_keys),
    order: ReadOnlyArray::from_array(order),
    defaults: ReadOnlyArray::makei(keys.length(), i => {
      raw.default_value(keys[i]).unwrap()
    }),
    keys: ReadOnlyArray::from_array(keys),
    groups: ReadOnlyArray::from_array(
      groups.map(group => ReadOnlyArray::from_array(group)),
    ),
  }
}

///|
/// Each bound key once, in the order of its first binding. Allocates nothing.
pub fn[K] ControlBindingMap::keys(
  self : ControlBindingMap[K],
) -> ReadOnlyArray[K] {
  self.keys
}

///|
/// Number of validated bindings in this map.
pub fn[K] ControlBindingMap::length(self : ControlBindingMap[K]) -> Int32 {
  self.order.length()
}

///|
/// Validate all bindings against the compiled template and transition
/// to the proven-valid ControlBindingMap. A key may bind several targets.
/// Returns the error of the first failing binding, in binding order. A graph
/// binding is checked in this order: no earlier binding of its key targets
/// the same parameter, a finite non-zero scale, node index bounds, slot
/// compatibility with the authoring node kind, then post-optimization
/// liveness (rejects bindings on nodes eliminated by optimize_graph). A
/// voice-frame binding is checked for an earlier binding of its key to the
/// same parameter only.
pub fn[K : Eq] ControlBindingBuilder::build(
  self : ControlBindingBuilder[K],
  compiled_template : AnalyzedGraph,
) -> Result[ControlBindingMap[K], ControlBindingError[K]] {
  match self.raw.build(compiled_template.raw()) {
    Ok(map) => Ok(ControlBindingMap::from_internal(map))
    Err(error) => Err(control_binding_error_from_internal(error))
  }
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
  for index in 0..<self.order.length() {
    match (self.order[index], value_of(self.order_keys[index])) {
      (Graph(target, unit~, scale~), Some(value)) =>
        result.push(
          GraphControl::set_param(
            target.node(),
            target.slot(),
            unit.convert(value) * scale,
          ),
        )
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
/// Visit each binding whose key `value_of` gives a value, with that value in
/// score units, in binding order: the order a note's onset writes them.
pub fn[K] ControlBindingMap::each_target(
  self : ControlBindingMap[K],
  value_of : (K) -> Double?,
  f : (BoundTarget, Double) -> Unit,
) -> Unit {
  for index in 0..<self.order.length() {
    if value_of(self.order_keys[index]) is Some(value) {
      f(self.order[index], value)
    }
  }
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
pub impl[K : Debug] Show for ControlBindingBuilder[K] with fn output(
  self,
  logger,
) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend ControlBindingBuilder with Show::{to_string, output}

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
