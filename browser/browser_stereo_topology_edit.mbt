///|
let stereo_topo_edit_level : @ref.Ref[Double] = Ref(1.0)

///|
/// The stereo topology proof controller, its level slot resolved once.
priv struct StereoTopologyProof {
  topology : @moondsp.DspTopologyController[String]
  level : @moondsp.ControlSlot
}

///|
let compiled_stereo_topology_edit : GraphSlot[StereoTopologyProof] = GraphSlot(compile=fn(
  ctx,
) raise {
  let topology = @moondsp.DspTopologyController::from_document(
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
    channels=Stereo,
  )
  let level = topology.slot("level").unwrap()
  { topology, level, }
})

///|
/// Initialize the browser proof graph that runs through a stereo
/// `DspTopologyController`.
#export_name("init_compiled_stereo_topology_edit_graph")
pub fn init_compiled_stereo_topology_edit_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if compiled_stereo_topology_edit.ensure(sample_rate, block_size) {
    clear_browser_error()
    true
  } else {
    set_browser_init_error(
      "compiled_stereo_topology_edit.init",
      compiled_stereo_topology_edit.failure(),
    )
  }
}

///|
/// Queue the fixed browser stereo topology edit that replaces the pan node.
/// WHY no idempotency guard (unlike mono topology_edit's `inserted` bool):
/// Replace is inherently idempotent — replacing with the same node is a no-op.
#export_name("queue_compiled_stereo_topology_edit")
pub fn queue_compiled_stereo_topology_edit() -> Bool {
  let topology = match compiled_stereo_topology_edit.graph.val {
    Some(proof) => proof.topology
    None =>
      return set_browser_not_initialized("compiled_stereo_topology_edit.queue")
  }
  try
    topology.queue_topology_edit(
      @moondsp.GraphTopologyEdit::Replace(
        "pan",
        @moondsp.DspNode::pan("level", BROWSER_STEREO_TOPOLOGY_EDIT_NEW_PAN),
      ),
    )
  catch {
    error =>
      set_browser_topology_queue_error(
        "compiled_stereo_topology_edit.queue", error,
      )
  } noraise {
    _ => {
      clear_browser_error()
      true
    }
  }
}

///|
/// Update the fixed browser stereo topology-edit level control.
#export_name("set_compiled_stereo_topology_edit_level")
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
/// Run one render quantum through the browser proof stereo
/// `DspTopologyController` graph.
#export_name("process_compiled_stereo_topology_edit_block")
pub fn process_compiled_stereo_topology_edit_block(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if !compiled_stereo_topology_edit.ensure(sample_rate, block_size) {
    return set_browser_init_error(
      "compiled_stereo_topology_edit.process",
      compiled_stereo_topology_edit.failure(),
    )
  }
  let proof = compiled_stereo_topology_edit.graph_val()
  let topology = proof.topology
  if topology.write(proof.level, stereo_topo_edit_level.val) is Some(_) {
    return set_browser_control_error(
      "compiled_stereo_topology_edit.process",
      topology.last_rejection(),
    )
  }
  topology.process(compiled_stereo_topology_edit.ctx_val())
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent stereo topology-edit browser left block.
#export_name("compiled_stereo_topology_edit_left_sample")
pub fn compiled_stereo_topology_edit_left_sample(index : Int32) -> Double {
  match compiled_stereo_topology_edit.graph.val {
    Some(proof) => @slot.checked_sample(index, proof.topology.left())
    None => 0.0
  }
}

///|
/// Read one sample from the most recent stereo topology-edit browser right block.
#export_name("compiled_stereo_topology_edit_right_sample")
pub fn compiled_stereo_topology_edit_right_sample(index : Int32) -> Double {
  match compiled_stereo_topology_edit.graph.val {
    Some(proof) => @slot.checked_sample(index, proof.topology.right())
    None => 0.0
  }
}

///|
fn reset_compiled_stereo_topology_edit_graph() -> Unit {
  compiled_stereo_topology_edit.reset()
  stereo_topo_edit_level.val = 1.0
  clear_browser_error()
}
