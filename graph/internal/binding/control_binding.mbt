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
#derive(Debug, Eq)
priv struct ControlBinding[K] {
  key : K
  target : BindingTarget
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
  priv bindings : Array[ControlBinding[K]]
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
      // A new voice starts with unit gain, centre pan, and no send.
      Voice(Gain) => {
        defaults.push(1.0)
        continue
      }
      Voice(Pan | Send) => {
        defaults.push(0.0)
        continue
      }
    }
    if scale == 0.0 || scale.is_nan() || scale.is_inf() {
      return Err(InvalidScale(binding.key))
    }
    if node_index < 0 || node_index >= compiled_template.length() {
      return Err(ControlBindingError::InvalidNodeIndex(node_index))
    }
    if !@model.node_accepts_slot(compiled_template.node_at(node_index), slot) {
      return Err(ControlBindingError::InvalidSlotForNode(node_index, slot))
    }
    if !compiled_template.is_node_live(node_index) {
      return Err(ControlBindingError::OrphanBinding(binding.key, node_index))
    }
    let node = compiled_template.node_at(node_index)
    defaults.push(
      unit.invert(
        (match slot {
          Value0 => node.value0()
          Value1 => node.value1()
          Value2 => node.value2()
          Value3 => node.value3()
          Value4 => node.value4()
          DelaySamples => node.delay_samples().to_double()
        }) /
        scale,
      ),
    )
  }
  // WHY copy: self.bindings is a mutable Array shared with the builder.
  // Without copying, post-build bind() calls would mutate the validated map,
  // breaking the proven-valid invariant.
  Ok({ bindings: self.bindings.copy(), defaults, })
}

///|
/// Convert score controls to graph controls using the validated bindings.
/// Emits GraphControl::set_param, in target units and scaled, for each
/// graph binding whose key `value_of` gives a value, in binding insertion
/// order. Missing keys are
/// skipped; unrecognized keys and voice-frame keys are ignored. Values are
/// passed through without domain validation.
pub fn[K] ControlBindingMap::resolve_controls(
  self : ControlBindingMap[K],
  value_of : (K) -> Double?,
) -> Array[@model.GraphControl] {
  let result : Array[@model.GraphControl] = []
  result.reserve_capacity(self.bindings.length())
  for i in 0..<self.bindings.length() {
    let binding = self.bindings[i]
    match (binding.target, value_of(binding.key)) {
      (Graph(node~, slot~, unit~, scale~), Some(value)) =>
        result.push(
          @model.GraphControl::set_param(
            node,
            slot,
            unit.convert(value) * scale,
          ),
        )
      _ => ()
    }
  }
  result
}

///|
/// Visit each voice-frame binding whose key `value_of` gives a value, in
/// binding order.
pub fn[K] ControlBindingMap::each_voice_value(
  self : ControlBindingMap[K],
  value_of : (K) -> Double?,
  f : (VoiceParam, Double) -> Unit,
) -> Unit {
  for binding in self.bindings {
    match (binding.target, value_of(binding.key)) {
      (Voice(param), Some(value)) => f(param, value)
      _ => ()
    }
  }
}

///|
/// Visit every binding, in binding order.
pub fn[K] ControlBindingMap::each_binding(
  self : ControlBindingMap[K],
  f : (K, BindingTarget) -> Unit,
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
