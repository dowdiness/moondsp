///|
/// Why a keyed control changes nothing.
#derive(Debug, Eq)
pub(all) enum GraphControlError[K] {
  UnknownKey(K)
  /// The key, the node and parameter of its target, and the converted value
  /// outside the parameter's domain.
  InvalidParamValue(K, String, GraphParam, Double)
  /// The key binds a gate, which takes only 0 or 1.
  InvalidGateValue(K, Double)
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
/// Why the graph compiled from `template` rejects `value` for `key`, or
/// `None`. Allocates nothing when it accepts.
fn[K : Eq] BoundTemplate::check(
  self : BoundTemplate[K],
  graph : @runtime.CompiledGraph,
  key : K,
  value : Double,
) -> GraphControlError[K]? {
  let index = self.bindings.index_of(key)
  guard index >= 0 else { return Some(UnknownKey(key)) }
  match self.keys.check(graph, index, value) {
    None => None
    Some(InvalidParamValue(_, target, converted)) =>
      Some(
        InvalidParamValue(
          key,
          target.name,
          graph_param_from_model(target.param),
          converted,
        ),
      )
    Some(InvalidGateValue(_, _, value)) => Some(InvalidGateValue(key, value))
    Some(BatchCapacityExceeded | UnknownKey(_)) => Some(UnknownKey(key))
  }
}

///|
/// Why the graph compiled from `template` rejects one of `controls`, or
/// `None`.
fn[K : Eq] BoundTemplate::check_all(
  self : BoundTemplate[K],
  graph : @runtime.CompiledGraph,
  controls : Array[(K, Double)],
) -> GraphControlError[K]? {
  for control in controls {
    if self.check(graph, control.0, control.1) is Some(error) {
      return Some(error)
    }
  }
  None
}

///|
/// Write `value` to every target of `key`, which `check` accepted.
fn[K : Eq] BoundTemplate::apply(
  self : BoundTemplate[K],
  graph : @runtime.CompiledGraph,
  key : K,
  value : Double,
) -> Unit {
  self.keys.apply(graph, self.bindings.index_of(key), value)
}

///|
fn[K : Eq] BoundTemplate::apply_all(
  self : BoundTemplate[K],
  graph : @runtime.CompiledGraph,
  controls : Array[(K, Double)],
) -> Unit {
  for control in controls {
    self.apply(graph, control.0, control.1)
  }
}

///|
fn[K] result_of(
  error : GraphControlError[K]?,
) -> Result[Unit, GraphControlError[K]] {
  match error {
    None => Ok(())
    Some(error) => Err(error)
  }
}

///|
/// Set every target of `key` to `value`: a parameter takes
/// `unit.convert(value) * scale`, a gate opens at 1 and closes at 0.
pub fn[K : Eq] Dsp::set(
  self : Dsp[K],
  key : K,
  value : Double,
) -> Result[Unit, GraphControlError[K]] {
  let graph = self.raw.raw_graph()
  if self.template.check(graph, key, value) is Some(error) {
    return Err(error)
  }
  self.template.apply(graph, key, value)
  Ok(())
}

///|
/// Check every control, then set them in order, or report the first rejected
/// control.
pub fn[K : Eq] Dsp::set_all(
  self : Dsp[K],
  controls : Array[(K, Double)],
) -> Result[Unit, GraphControlError[K]] {
  let graph = self.raw.raw_graph()
  if self.template.check_all(graph, controls) is Some(error) {
    return Err(error)
  }
  self.template.apply_all(graph, controls)
  Ok(())
}

///|
/// What `set_all(controls)` would report, changing nothing.
pub fn[K : Eq] Dsp::check_all(
  self : Dsp[K],
  controls : Array[(K, Double)],
) -> Result[Unit, GraphControlError[K]] {
  result_of(self.template.check_all(self.raw.raw_graph(), controls))
}

///|
/// Set every target of `key` to `value`; see `Dsp::set`.
pub fn[K : Eq] StereoDsp::set(
  self : StereoDsp[K],
  key : K,
  value : Double,
) -> Result[Unit, GraphControlError[K]] {
  let graph = self.raw.raw_graph()
  if self.template.check(graph, key, value) is Some(error) {
    return Err(error)
  }
  self.template.apply(graph, key, value)
  Ok(())
}

///|
/// Check every control, then set them in order; see `Dsp::set_all`.
pub fn[K : Eq] StereoDsp::set_all(
  self : StereoDsp[K],
  controls : Array[(K, Double)],
) -> Result[Unit, GraphControlError[K]] {
  let graph = self.raw.raw_graph()
  if self.template.check_all(graph, controls) is Some(error) {
    return Err(error)
  }
  self.template.apply_all(graph, controls)
  Ok(())
}

///|
/// What `set_all(controls)` would report, changing nothing.
pub fn[K : Eq] StereoDsp::check_all(
  self : StereoDsp[K],
  controls : Array[(K, Double)],
) -> Result[Unit, GraphControlError[K]] {
  result_of(self.template.check_all(self.raw.raw_graph(), controls))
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
/// Set `target`, resolved against the template this graph was compiled
/// from, to `value` projected into its domain: the nearest value the
/// parameter accepts. Allocates nothing.
pub fn[K] Dsp::write(
  self : Dsp[K],
  target : ParamTarget,
  value : Double,
) -> Unit {
  self.raw.write(target.raw, value)
}

///|
/// Open or close `target`, resolved against the template this graph was
/// compiled from. Allocates nothing.
pub fn[K] Dsp::write_gate(
  self : Dsp[K],
  target : GateTarget,
  open : Bool,
) -> Unit {
  self.raw.raw_graph().gate(target.position, open)
}

///|
/// Open or close every envelope of this graph. Allocates nothing.
pub fn[K] Dsp::gate_envelopes(self : Dsp[K], open : Bool) -> Unit {
  self.raw.gate_envelopes(open)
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
