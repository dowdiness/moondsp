///|
/// Failure reason for runtime graph control APIs.
#derive(Debug)
pub enum GraphControlError {
  InvalidNodeIndex(Int32)
  /// The authoring node existed but was eliminated by graph optimization.
  OrphanNode(Int32)
  InvalidGateNode(Int32, DspNodeKind)
  InvalidSlotForNode(Int32, DspNodeKind, GraphParamSlot)
  InvalidParamValue(Int32, DspNodeKind, GraphParamSlot, Double)
  MissingRuntimeState(Int32, DspNodeKind)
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
/// Apply one runtime control message, returning a specific rejection reason.
pub fn Dsp::apply_control(
  self : Dsp,
  control : GraphControl,
) -> Result[Unit, GraphControlError] {
  self.0.apply_control_impl(control)
}

///|
/// Apply a runtime control batch transactionally.
pub fn Dsp::apply_controls(
  self : Dsp,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  self.0.apply_controls_impl(controls)
}

///|
/// Validate a runtime control batch without mutating the compiled graph.
pub fn Dsp::validate_controls(
  self : Dsp,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  self.0.validate_controls_impl(controls)
}

///|
/// Allocation-conscious gate-on primitive for prevalidated host paths.
pub fn Dsp::gate_on_bool(self : Dsp, node_index : Int32) -> Bool {
  self.0.apply_gate_control_bool_impl(node_index, true)
}

///|
/// Allocation-conscious gate-off primitive for prevalidated host paths.
pub fn Dsp::gate_off_bool(self : Dsp, node_index : Int32) -> Bool {
  self.0.apply_gate_control_bool_impl(node_index, false)
}

///|
/// Set `target` to `value` projected into its domain. Total: `target` was
/// resolved against the template this graph was compiled from. Allocates
/// nothing.
pub fn Dsp::write(
  self : Dsp,
  target : @model.ParamTarget,
  value : Double,
) -> Unit {
  let graph = self.0
  let index = graph.index_map[target.node]
  let node = graph.nodes[index]
  @model.set_node_param(
    node,
    target.slot,
    target.domain.project(value, graph.compile_sample_rate),
  )
  apply_runtime_param_side_effect(graph, index, node, target.slot)
}

///|
/// Reset this graph for a new note and apply `controls` to its defaults, or
/// change nothing when one is rejected.
pub fn Dsp::start_note(
  self : Dsp,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  let graph = self.0
  graph.controls.begin(graph.default_nodes)
  for control in controls {
    match graph.prepare_control(control) {
      Ok(_) => ()
      Err(error) => return Err(error)
    }
  }
  graph.reset_runtime_state()
  graph.commit_prepared_controls()
  Ok(())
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
pub fn Dsp::is_voice_finished(self : Dsp) -> Bool {
  let nodes = self.0.nodes
  let env_states = self.0.env_states
  for i = 0; i < nodes.length(); i = i + 1 {
    if nodes[i].kind() is Adsr &&
      env_states[i] is Some(adsr) &&
      !(adsr.stage() is EnvStage::Idle) {
      return false
    }
  }
  let last_index = nodes.length() - 1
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
/// Apply a runtime control batch transactionally.
pub fn StereoDsp::apply_controls(
  self : StereoDsp,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  self.0.apply_controls_impl(controls)
}

///|
/// Validate a runtime control batch without mutating the compiled graph.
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
  self.controls.begin(self.nodes)
  match self.prepare_control(control) {
    Err(error) => Err(error)
    Ok(_) => {
      self.commit_prepared_controls()
      Ok(())
    }
  }
}

///|
pub fn CompiledGraph::apply_controls_impl(
  self : CompiledGraph,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  match self.prepare_controls(controls) {
    Ok(_) => {
      self.commit_prepared_controls()
      Ok(())
    }
    Err(error) => Err(error)
  }
}

///|
pub fn CompiledGraph::apply_controls_to_pair(
  self : CompiledGraph,
  other : CompiledGraph,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  match self.prepare_controls(controls) {
    Err(error) => Err(error)
    Ok(_) =>
      match other.prepare_controls(controls) {
        Err(error) => Err(error)
        Ok(_) => {
          self.commit_prepared_controls()
          other.commit_prepared_controls()
          Ok(())
        }
      }
  }
}

///|
fn CompiledGraph::prepare_controls(
  self : CompiledGraph,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  self.controls.begin(self.nodes)
  for control in controls {
    match self.prepare_control(control) {
      Ok(_) => ()
      Err(error) => return Err(error)
    }
  }
  Ok(())
}

///|
fn CompiledGraph::prepare_control(
  self : CompiledGraph,
  control : GraphControl,
) -> Result[Unit, GraphControlError] {
  let compiled_index = match self.compiled_index_result(control.node_index()) {
    Ok(index) => index
    Err(error) => return Err(error)
  }
  match control.kind() {
    GateOn | GateOff => {
      guard self.controls.targets[compiled_index] is Envelope(target) else {
        let kind = self.nodes[compiled_index].kind()
        if kind is Adsr {
          return Err(
            GraphControlError::MissingRuntimeState(control.node_index(), kind),
          )
        }
        return Err(
          GraphControlError::InvalidGateNode(control.node_index(), kind),
        )
      }
      target.gate = fold_gate_state(target.gate, control.kind() is GateOn)
      Ok(())
    }
    SetParam => {
      let slot = control.slot()
      let value = control.value()
      let node = self.controls.nodes[compiled_index]
      guard @model.param_domain(node, slot) is Some(domain) else {
        return Err(
          GraphControlError::InvalidSlotForNode(
            control.node_index(),
            node.kind(),
            slot,
          ),
        )
      }
      guard domain.contains(value, self.compile_sample_rate) else {
        return Err(
          GraphControlError::InvalidParamValue(
            control.node_index(),
            node.kind(),
            slot,
            value,
          ),
        )
      }
      @model.set_node_param(node, slot, value)
      self.controls.touched[compiled_index] = true
      Ok(())
    }
  }
}

///|
fn CompiledGraph::commit_prepared_controls(self : CompiledGraph) -> Unit {
  for i = 0; i < self.nodes.length(); i = i + 1 {
    if self.controls.touched[i] {
      let source = self.controls.nodes[i]
      let target = self.nodes[i]
      copy_node_parameters(source, target)
      match self.controls.targets[i] {
        Plain => ()
        Envelope(target) =>
          target.state.set_parameters(
            attack_ms=source.value0(),
            decay_ms=source.value1(),
            sustain=source.value2(),
            release_ms=source.value3(),
          )
        Delay(delay) => {
          delay.set_feedback(source.value0())
          delay.set_delay_samples(source.delay_samples())
        }
        StereoDelay(left, right) => {
          left.set_feedback(source.value0())
          left.set_delay_samples(source.delay_samples())
          right.set_feedback(source.value0())
          right.set_delay_samples(source.delay_samples())
        }
      }
    }
    match self.controls.targets[i] {
      Envelope(target) =>
        match target.gate {
          None => ()
          On => target.state.gate_on()
          Off => target.state.gate_off()
          OnThenOff => {
            target.state.gate_on()
            target.state.gate_off()
          }
        }
      _ => ()
    }
  }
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
        match graph.0.prepare_controls(controls) {
          Ok(_) => ()
          Err(error) => return Err(wrap_error(error))
        }
    }
  }
  for target in targets {
    match target {
      Ok(graph) => graph.0.commit_prepared_controls()
      Err(_) =>
        abort("prepared target list changed during synchronous adoption")
    }
  }
  Ok(())
}

///|
pub fn CompiledGraph::validate_controls_impl(
  self : CompiledGraph,
  controls : Array[GraphControl],
) -> Result[Unit, GraphControlError] {
  self.prepare_controls(controls)
}

///|
fn CompiledGraph::compiled_index_result(
  self : CompiledGraph,
  node_index : Int32,
) -> Result[Int32, GraphControlError] {
  match self.compiled_index_for(node_index) {
    Some(compiled) => Ok(compiled)
    None =>
      if node_index < 0 || node_index >= self.index_map.length() {
        Err(GraphControlError::InvalidNodeIndex(node_index))
      } else {
        Err(GraphControlError::OrphanNode(node_index))
      }
  }
}

///|
fn CompiledGraph::apply_gate_control_bool_impl(
  self : CompiledGraph,
  node_index : Int32,
  gate_on : Bool,
) -> Bool {
  match self.compiled_index_for(node_index) {
    None => false
    Some(compiled_index) =>
      match self.env_states[compiled_index] {
        Some(env) => {
          if gate_on {
            env.gate_on()
          } else {
            env.gate_off()
          }
          true
        }
        None => false
      }
  }
}

///|
pub fn updated_model_node_param_result(
  node : @model.DspNode,
  node_index : Int32,
  slot : GraphParamSlot,
  value : Double,
  sample_rate : Double,
) -> Result[@model.DspNode, GraphControlError] {
  let kind = node.kind()
  guard @model.param_domain(node, slot) is Some(domain) else {
    return Err(GraphControlError::InvalidSlotForNode(node_index, kind, slot))
  }
  guard domain.contains(value, sample_rate) else {
    return Err(
      GraphControlError::InvalidParamValue(node_index, kind, slot, value),
    )
  }
  let updated = @model.clone_node(node)
  @model.set_node_param(updated, slot, value)
  Ok(updated)
}

///|
/// Carry a parameter change into the runtime state that holds it.
fn apply_runtime_param_side_effect(
  graph : CompiledGraph,
  compiled_index : Int32,
  node : @model.DspNode,
  slot : GraphParamSlot,
) -> Unit {
  match (node.kind(), slot) {
    (Adsr, _) =>
      if graph.env_states[compiled_index] is Some(env) {
        env.set_parameters(
          attack_ms=node.value0(),
          decay_ms=node.value1(),
          sustain=node.value2(),
          release_ms=node.value3(),
        )
      }
    (Delay, Value0 | DelaySamples) =>
      if graph.delay_states[compiled_index] is Some(delay) {
        delay.set_feedback(node.value0())
        delay.set_delay_samples(node.delay_samples())
      }
    (StereoDelay, Value0 | DelaySamples) =>
      if graph.stereo_delay_left_states[compiled_index] is Some(left) &&
        graph.stereo_delay_right_states[compiled_index] is Some(right) {
        left.set_feedback(node.value0())
        left.set_delay_samples(node.delay_samples())
        right.set_feedback(node.value0())
        right.set_delay_samples(node.delay_samples())
      }
    _ => ()
  }
}

///|
fn make_graph_delay_state(node : @model.DspNode) -> DelayLine? {
  match node.kind() {
    Delay =>
      Some(
        DelayLine(
          node.delay_max_samples(),
          delay_samples=node.delay_samples(),
          feedback=node.value0(),
        ),
      )
    _ => None
  }
}
