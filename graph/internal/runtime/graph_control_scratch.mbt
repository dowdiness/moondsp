///|
/// Preallocated, private staging state for one compiled graph's controls.
/// The arrays are sized by graph node count, never by a control batch.
priv enum PreparedGate {
  None
  On
  Off
  OnThenOff
}

///|
priv struct EnvelopeControl {
  state : Adsr
  mut gate : PreparedGate
}

///|
priv struct ControlScratch {
  nodes : FixedArray[@model.DspNode]
  touched : FixedArray[Bool]
}

///|
fn make_control_scratch(
  fixed_nodes : FixedArray[@model.DspNode],
) -> ControlScratch {
  let count = fixed_nodes.length()
  {
    nodes: FixedArray::makei(count, i => @model.clone_node(fixed_nodes[i])),
    touched: FixedArray::make(count, false),
  }
}

///|
/// Start staging a control batch from `source`: every parameter copied, none
/// touched, and no envelope gate staged.
fn CompiledGraph::begin_controls(
  self : CompiledGraph,
  source : FixedArray[@model.DspNode],
) -> Unit {
  let controls = self.controls
  for i = 0; i < controls.nodes.length(); i = i + 1 {
    copy_node_parameters(source[i], controls.nodes[i])
    controls.touched[i] = false
    if self.runtimes[i] is Adsr(env) {
      env.gate = PreparedGate::None
    }
  }
}

///|
fn copy_node_parameters(
  source : @model.DspNode,
  target : @model.DspNode,
) -> Unit {
  @model.restore_node_runtime_params(target, source)
}

///|
fn fold_gate_state(previous : PreparedGate, gate_on : Bool) -> PreparedGate {
  if gate_on {
    PreparedGate::On
  } else {
    match previous {
      PreparedGate::On => PreparedGate::OnThenOff
      PreparedGate::OnThenOff => PreparedGate::OnThenOff
      PreparedGate::Off => PreparedGate::Off
      PreparedGate::None => PreparedGate::Off
    }
  }
}
