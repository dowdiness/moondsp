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
/// A score value in this unit, as its target takes it.
pub fn ControlUnit::convert(self : ControlUnit, value : Double) -> Double {
  match self {
    Linear => value
    MidiToHz => 440.0 * @math.pow(2.0, (value - 69.0) / 12.0)
    SecondsToMs => value * 1000.0
  }
}

///|
/// A target value back in score units.
pub fn ControlUnit::invert(self : ControlUnit, value : Double) -> Double {
  match self {
    Linear => value
    MidiToHz => 69.0 + 12.0 * @math.log2(value / 440.0)
    SecondsToMs => value / 1000.0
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
/// What a bound key sets. A graph parameter takes the score value through
/// `unit`, times `scale`, so one key can drive several parameters at fixed
/// ratios (ADR-0038). A voice-frame parameter takes the score value as it is.
#derive(Debug, Eq)
pub(all) enum BindingTarget {
  Graph(
    node~ : Int32,
    slot~ : @model.GraphParamSlot,
    unit~ : ControlUnit,
    scale~ : Double,
  )
  Voice(VoiceParam)
}

///|
pub extend BindingTarget with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend BindingTarget with Eq::{not_equal, equal}

///|
#derive(Debug)
priv struct ControlBinding[K] {
  key : K
  target : BindingTarget
}

///|
/// What a validated binding sets: a resolved graph parameter, or a
/// voice-frame parameter.
#derive(Debug, Eq)
pub(all) enum ValidTarget {
  Graph(@model.ParamTarget, unit~ : ControlUnit, scale~ : Double)
  Voice(VoiceParam)
}

///|
pub extend ValidTarget with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ValidTarget with Eq::{not_equal, equal}

///|
#derive(Debug, Eq)
priv struct ValidBinding[K] {
  key : K
  target : ValidTarget
}

///|
#derive(Debug, Eq)
pub enum ControlBindingError[K] {
  InvalidNodeIndex(Int32)
  InvalidSlotForNode(Int32, @model.GraphParamSlot)
  /// The key binds this graph parameter twice.
  DuplicateGraphBinding(K, Int32, @model.GraphParamSlot)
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
#derive(Debug)
pub struct ControlBindingBuilder[K] {
  priv bindings : Array[ControlBinding[K]]
}

///|
pub extend ControlBindingBuilder with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub fn[K] ControlBindingBuilder::ControlBindingBuilder() -> ControlBindingBuilder[
  K,
] {
  { bindings: [], }
}

///|
/// Add a binding. A key may bind several targets. Mutates internal array,
/// returns self for chaining.
pub fn[K] ControlBindingBuilder::bind(
  self : ControlBindingBuilder[K],
  key~ : K,
  target~ : BindingTarget,
) -> ControlBindingBuilder[K] {
  self.bindings.push({ key, target, })
  self
}

///|
/// Proven-valid control bindings. Validated against a specific
/// AnalyzedGraph at build time (bounds + slot compatibility +
/// orphan detection + no key binding one parameter twice).
///
/// No public constructor — only reachable through ControlBindingBuilder::build().
///
/// WARNING: A ControlBindingMap's validity is tied to the template it was
/// built against. After VoicePool::set_template swaps to a new template,
/// bindings validated against the prior template remain type-level valid
/// but may silently retarget the wrong kind of node or no-op against
/// nodes the new template's optimize_graph eliminated. Rebuild the
/// ControlBindingMap whenever the template changes. Structural staleness
/// detection is tracked as a follow-up.
#derive(Debug, Eq)
pub struct ControlBindingMap[K] {
  priv bindings : Array[ValidBinding[K]]
  priv defaults : Array[Double]
}

///|
pub extend ControlBindingMap with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ControlBindingMap with Eq::{not_equal, equal}

///|
/// Number of validated bindings in this map.
pub fn[K] ControlBindingMap::length(self : ControlBindingMap[K]) -> Int32 {
  self.bindings.length()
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
  compiled_template : @template.AnalyzedGraph,
) -> Result[ControlBindingMap[K], ControlBindingError[K]] {
  let valid : Array[ValidBinding[K]] = []
  let defaults : Array[Double] = []
  for i in 0..<self.bindings.length() {
    let binding = self.bindings[i]
    for j in 0..<i {
      let earlier = self.bindings[j]
      guard earlier.key == binding.key else { continue }
      match (earlier.target, binding.target) {
        (Graph(node~, slot~, ..), Graph(node=other_node, slot=other_slot, ..)) if node ==
          other_node &&
          slot == other_slot =>
          return Err(DuplicateGraphBinding(binding.key, node, slot))
        (Voice(param), Voice(other_param)) if param == other_param =>
          return Err(DuplicateVoiceBinding(binding.key, param))
        _ => ()
      }
    }
    let (node_index, slot, unit, scale) = match binding.target {
      Graph(node~, slot~, unit~, scale~) => (node, slot, unit, scale)
      Voice(param) => {
        valid.push({ key: binding.key, target: Voice(param), })
        // A new voice starts with unit gain, centre pan, and no send.
        defaults.push(if param is Gain { 1.0 } else { 0.0 })
        continue
      }
    }
    if scale == 0.0 || scale.is_nan() || scale.is_inf() {
      return Err(InvalidScale(binding.key))
    }
    let target = match compiled_template.param_target(node_index, slot) {
      Ok(target) => target
      Err(NodeOutOfRange) =>
        return Err(ControlBindingError::InvalidNodeIndex(node_index))
      Err(SlotNotSettable) =>
        return Err(ControlBindingError::InvalidSlotForNode(node_index, slot))
      Err(NodeEliminated) =>
        return Err(ControlBindingError::OrphanBinding(binding.key, node_index))
    }
    valid.push({ key: binding.key, target: Graph(target, unit~, scale~), })
    defaults.push(
      unit.invert(
        @model.node_param(compiled_template.node_at(node_index), slot) / scale,
      ),
    )
  }
  Ok({ bindings: valid, defaults, })
}

///|
/// Visit every binding, in binding order.
pub fn[K] ControlBindingMap::each_binding(
  self : ControlBindingMap[K],
  f : (K, ValidTarget) -> Unit,
) -> Unit {
  for binding in self.bindings {
    f(binding.key, binding.target)
  }
}

///|
/// Read the default captured when these bindings were validated, in score
/// units, from the key's first binding.
pub fn[K : Eq] ControlBindingMap::default_value(
  self : ControlBindingMap[K],
  key : K,
) -> Double? {
  for i in 0..<self.bindings.length() {
    if self.bindings[i].key == key {
      return Some(self.defaults[i])
    }
  }
  None
}
