///|
let stereo_topo_edit_level : @ref.Ref[Double] = Ref(1.0)

///|
/// The stereo topology proof controller, its level slot resolved once.
priv struct StereoTopologyProof {
  topology : @moondsp.StereoDspTopologyController[String]
  level : @moondsp.ControlSlot
}

///|
let compiled_stereo_topology_edit : GraphSlot[StereoTopologyProof, StereoOut] = GraphSlot(
  output=StereoOut(),
  compile=fn(ctx) {
    let topology = @moondsp.StereoDspTopologyController::from_document(
      try! @moondsp.GraphDocument::of([
        ("level", @moondsp.DspNode::constant(1.0)),
        (
          "pan",
          @moondsp.DspNode::pan("level", BROWSER_STEREO_TOPOLOGY_EDIT_OLD_PAN),
        ),
        ("out", @moondsp.DspNode::output("pan")),
      ]),
      node_params([("level", Value)]),
      ctx,
      crossfade_samples=BROWSER_STEREO_TOPOLOGY_EDIT_CROSSFADE_SAMPLES,
    ) catch {
      _ => return None
    }
    guard topology.slot("level") is Some(level) else { return None }
    Some({ topology, level, })
  },
)

///|
/// Initialize the browser proof graph that runs through
/// `StereoDspTopologyController`.
pub fn init_compiled_stereo_topology_edit_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if compiled_stereo_topology_edit.ensure(sample_rate, block_size) {
    clear_browser_error()
    true
  } else {
    set_browser_init_error("compiled_stereo_topology_edit.init")
  }
}

///|
/// Queue the fixed browser stereo topology edit that replaces the pan node.
/// WHY no idempotency guard (unlike mono topology_edit's `inserted` bool):
/// Replace is inherently idempotent — replacing with the same node is a no-op.
pub fn queue_compiled_stereo_topology_edit() -> Bool {
  let topology = match compiled_stereo_topology_edit.graph.val {
    Some(proof) => proof.topology
    None =>
      return set_browser_not_initialized("compiled_stereo_topology_edit.queue")
  }
  match
    topology.queue_topology_edit(
      @moondsp.GraphTopologyEdit::Replace(
        "pan",
        @moondsp.DspNode::pan("level", BROWSER_STEREO_TOPOLOGY_EDIT_NEW_PAN),
      ),
    ) {
    Ok(_) => {
      clear_browser_error()
      true
    }
    Err(error) =>
      set_browser_topology_queue_error(
        "compiled_stereo_topology_edit.queue", error,
      )
  }
}

///|
/// Update the fixed browser stereo topology-edit level control.
pub fn set_compiled_stereo_topology_edit_level(level : Double) -> Bool {
  if compiled_stereo_topology_edit.graph.val is None {
    return set_browser_not_initialized(
      "compiled_stereo_topology_edit.set_level",
    )
  }
  stereo_topo_edit_level.val = level
  clear_browser_error()
  true
}

///|
/// Run one render quantum through the browser proof
/// `StereoDspTopologyController` graph.
pub fn process_compiled_stereo_topology_edit_block(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if !compiled_stereo_topology_edit.ensure(sample_rate, block_size) {
    return set_browser_init_error("compiled_stereo_topology_edit.process")
  }
  let proof = compiled_stereo_topology_edit.graph_val()
  let topology = proof.topology
  if topology.write(proof.level, stereo_topo_edit_level.val) is Some(_) {
    return set_browser_control_error(
      "compiled_stereo_topology_edit.process",
      topology.last_rejection(),
    )
  }
  topology.process(
    compiled_stereo_topology_edit.ctx_val(),
    compiled_stereo_topology_edit.output.left_buf(),
    compiled_stereo_topology_edit.output.right_buf(),
  )
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent stereo topology-edit browser left block.
pub fn compiled_stereo_topology_edit_left_sample(index : Int32) -> Double {
  compiled_stereo_topology_edit.output.left_sample(index)
}

///|
/// Read one sample from the most recent stereo topology-edit browser right block.
pub fn compiled_stereo_topology_edit_right_sample(index : Int32) -> Double {
  compiled_stereo_topology_edit.output.right_sample(index)
}

///|
fn reset_compiled_stereo_topology_edit_graph() -> Unit {
  compiled_stereo_topology_edit.reset()
  stereo_topo_edit_level.val = 1.0
  clear_browser_error()
}
