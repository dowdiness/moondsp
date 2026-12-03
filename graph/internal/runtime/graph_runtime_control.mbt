///|
#derive(Debug)
pub(all) enum GraphControlError {
  UnknownNode(String)
  OrphanNode(String)
  InvalidGateNode(String, DspNodeKind)
  InvalidParamForNode(String, DspNodeKind, GraphParam)
  InvalidParamValue(String, DspNodeKind, GraphParam, Double)
}

///|
pub extend GraphControlError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for GraphControlError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphControlError with Show::{to_string, output}

///|
pub fn Dsp::apply_control(
  self : Dsp,
  control : GraphControl,
) -> Result[Unit, GraphControlError] {
  self.0.apply_control_impl(control)
}

///|
pub fn Dsp::apply_controls(
  self : Dsp,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  self.0.apply_controls_impl(controls)
}

///|
pub fn Dsp::validate_controls(
  self : Dsp,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  self.0.validate_controls_impl(controls)
}

///|
pub fn Dsp::gate_on_bool(self : Dsp, node : String) -> Bool {
  self.0.gate(self.0.position(node), true)
}

///|
pub fn Dsp::gate_off_bool(self : Dsp, node : String) -> Bool {
  self.0.gate(self.0.position(node), false)
}

///|
/// The authoring position of the node named `name`, or -1. Allocates nothing.
fn CompiledGraph::position(self : CompiledGraph, name : String) -> Int32 {
  @model.name_position(self.names, name)
}

///|
pub fn Dsp::write(
  self : Dsp,
  target : @model.ParamTarget,
  value : Double,
) -> Unit {
  let graph = self.0
  graph.nodes[graph.index_map[target.node]].set(
    target.param,
    target.domain.project(value, graph.compile_sample_rate),
    graph.compile_sample_rate,
  )
}

///|
pub fn Dsp::start_note(
  self : Dsp,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  let graph = self.0
  match graph.check_controls(controls) {
    Some(error) => Err(error)
    None => {
      graph.reset_runtime_state()
      graph.apply_checked(controls)
      Ok(())
    }
  }
}

///|
pub fn Dsp::is_voice_finished(self : Dsp) -> Bool {
  for node in self.0.nodes {
    if node is Adsr(env~, ..) && !(env.stage() is EnvStage::Idle) {
      return false
    }
  }
  let last_index = self.0.nodes.length() - 1
  if last_index < 0 {
    return true
  }
  let output_buf = self.0.buffers[last_index]
  for i = 0; i < output_buf.length(); i = i + 1 {
    if output_buf.get(i).abs() > 0.0001 {
      return false
    }
  }
  true
}

///|
pub fn StereoDsp::apply_control(
  self : StereoDsp,
  control : GraphControl,
) -> Result[Unit, GraphControlError] {
  self.0.apply_control_impl(control)
}

///|
pub fn StereoDsp::apply_controls(
  self : StereoDsp,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  self.0.apply_controls_impl(controls)
}

///|
pub fn StereoDsp::validate_controls(
  self : StereoDsp,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  self.0.validate_controls_impl(controls)
}

///|
pub fn CompiledGraph::apply_control_impl(
  self : CompiledGraph,
  control : GraphControl,
) -> Result[Unit, GraphControlError] {
  match self.check_control(control) {
    Some(error) => Err(error)
    None => {
      self.apply_param(control)
      self.apply_gate(control)
      Ok(())
    }
  }
}

///|
pub fn CompiledGraph::apply_controls_impl(
  self : CompiledGraph,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  match self.check_controls(controls) {
    Some(error) => Err(error)
    None => {
      self.apply_checked(controls)
      Ok(())
    }
  }
}

///|
pub fn CompiledGraph::apply_controls_to_pair(
  self : CompiledGraph,
  other : CompiledGraph,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  match self.check_controls(controls) {
    Some(error) => return Err(error)
    None => ()
  }
  match other.check_controls(controls) {
    Some(error) => return Err(error)
    None => ()
  }
  self.apply_checked(controls)
  other.apply_checked(controls)
  Ok(())
}

///|
pub fn[T] Dsp::apply_controls_to_all(
  targets : Array[Result[Dsp, T]],
  controls : Array[GraphControl],
  wrap_error : (GraphControlError) -> T,
) -> Result[Unit, T] {
  for target in targets {
    match target {
      Err(error) => return Err(error)
      Ok(graph) =>
        match graph.0.check_controls(controls) {
          Some(error) => return Err(wrap_error(error))
          None => ()
        }
    }
  }
  for target in targets {
    if target is Ok(graph) {
      graph.0.apply_checked(controls)
    }
  }
  Ok(())
}

///|
pub fn CompiledGraph::validate_controls_impl(
  self : CompiledGraph,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  match self.check_controls(controls) {
    Some(error) => Err(error)
    None => Ok(())
  }
}

///|
fn CompiledGraph::check_controls(
  self : CompiledGraph,
  controls : Array[GraphControl],
) -> GraphControlError? {
  for control in controls {
    if self.check_control(control) is Some(error) {
      return Some(error)
    }
  }
  None
}

///|
fn CompiledGraph::apply_checked(
  self : CompiledGraph,
  controls : Array[GraphControl],
) -> Unit {
  for control in controls {
    self.apply_param(control)
  }
  for control in controls {
    self.apply_gate(control)
  }
}

///|
fn CompiledGraph::check_control(
  self : CompiledGraph,
  control : GraphControl,
) -> GraphControlError? {
  let name = control.node()
  let authoring = self.position(name)
  guard authoring >= 0 else { return Some(UnknownNode(name)) }
  let index = self.index_map[authoring]
  guard index >= 0 else { return Some(OrphanNode(name)) }
  let template = self.template[index]
  match control.kind() {
    GateOn | GateOff =>
      if self.nodes[index] is Adsr(_) {
        None
      } else {
        Some(InvalidGateNode(name, template.kind()))
      }
    SetParam => {
      let param = control.param()
      match @model.param_domain(template, param) {
        None => Some(InvalidParamForNode(name, template.kind(), param))
        Some(domain) =>
          if domain.contains(control.value(), self.compile_sample_rate) {
            None
          } else {
            Some(
              InvalidParamValue(name, template.kind(), param, control.value()),
            )
          }
      }
    }
  }
}

///|
fn CompiledGraph::apply_param(
  self : CompiledGraph,
  control : GraphControl,
) -> Unit {
  if control.kind() is SetParam {
    self.nodes[self.index_map[self.position(control.node())]].set(
      control.param(),
      control.value(),
      self.compile_sample_rate,
    )
  }
}

///|
fn CompiledGraph::apply_gate(
  self : CompiledGraph,
  control : GraphControl,
) -> Unit {
  match control.kind() {
    GateOn => ignore(self.gate(self.position(control.node()), true))
    GateOff => ignore(self.gate(self.position(control.node()), false))
    SetParam => ()
  }
}

///|
fn CompiledGraph::gate(
  self : CompiledGraph,
  authoring : Int32,
  on : Bool,
) -> Bool {
  guard authoring >= 0 && authoring < self.index_map.length() else {
    return false
  }
  let index = self.index_map[authoring]
  guard index >= 0 && self.nodes[index] is Adsr(env~, ..) else { return false }
  if on {
    env.gate_on()
  } else {
    env.gate_off()
  }
  true
}

///|
pub fn updated_model_node_param_result(
  node : @model.DspNode,
  name : String,
  param : GraphParam,
  value : Double,
  sample_rate : Double,
) -> Result[@model.DspNode, GraphControlError] {
  let kind = node.kind()
  guard @model.param_domain(node, param) is Some(domain) else {
    return Err(GraphControlError::InvalidParamForNode(name, kind, param))
  }
  guard domain.contains(value, sample_rate) else {
    return Err(GraphControlError::InvalidParamValue(name, kind, param, value))
  }
  let updated = @model.clone_node(node)
  @model.set_node_param(updated, param, value)
  Ok(updated)
}
