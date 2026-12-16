///|
priv struct StereoTopologyEditState {
  mut level : Double
}

///|
let stereo_topo_edit : StereoTopologyEditState = { level: 1.0, }

///|
/// The stereo topology proof controller, its level slot resolved once.
priv struct StereoTopologyProof {
  topology : @moondsp.PatchRuntime[String]
  level : @moondsp.ParamHandle[String]
}

///|
fn stereo_topo_edit_patch(
  level : Double,
  pan : Double,
) -> @moondsp.Patch[String] {
  try! @moondsp.Patch::build_stereo(b => {
    b.param("level", default=level).pan(pan)
  })
}

///|
let compiled_stereo_topology_edit : GraphSlot[StereoTopologyProof] = GraphSlot(compile=fn(
  ctx,
) raise {
  let topology = @moondsp.PatchRuntime(
    stereo_topo_edit_patch(1.0, BROWSER_STEREO_TOPOLOGY_EDIT_OLD_PAN),
    ctx,
    channels=Stereo,
  )
  let level = topology.control("level").unwrap()
  { topology, level, }
})

///|
/// Initialize the browser proof graph that runs through a stereo
/// `PatchRuntime`.
#export_name("init_compiled_stereo_topology_edit_graph")
pub fn init_compiled_stereo_topology_edit_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if compiled_stereo_topology_edit.ensure(sample_rate, block_size) is Some(_) {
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
#export_name("queue_compiled_stereo_topology_edit")
pub fn queue_compiled_stereo_topology_edit() -> Bool {
  let topology = match compiled_stereo_topology_edit.graph() {
    Some(proof) => proof.topology
    None =>
      return set_browser_not_initialized("compiled_stereo_topology_edit.queue")
  }
  try
    topology.swap(
      stereo_topo_edit_patch(
        stereo_topo_edit.level,
        BROWSER_STEREO_TOPOLOGY_EDIT_NEW_PAN,
      ),
      crossfade_samples=BROWSER_STEREO_TOPOLOGY_EDIT_CROSSFADE_SAMPLES,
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
  if compiled_stereo_topology_edit.graph() is None {
    return set_browser_not_initialized(
      "compiled_stereo_topology_edit.set_level",
    )
  }
  stereo_topo_edit.level = level
  clear_browser_error()
  true
}

///|
/// Run one render quantum through the browser proof stereo
/// `PatchRuntime` graph.
#export_name("process_compiled_stereo_topology_edit_block")
pub fn process_compiled_stereo_topology_edit_block(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  guard compiled_stereo_topology_edit.ensure(sample_rate, block_size)
    is Some(proof) else {
    return set_browser_init_error(
      "compiled_stereo_topology_edit.process",
      compiled_stereo_topology_edit.failure(),
    )
  }
  let topology = proof.topology
  if !(topology.set_handle(proof.level, stereo_topo_edit.level) is Applied) {
    return set_browser_control_error(
      "compiled_stereo_topology_edit.process",
      topology.last_rejection(),
    )
  }
  topology.process()
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent stereo topology-edit browser left block.
#export_name("compiled_stereo_topology_edit_left_sample")
pub fn compiled_stereo_topology_edit_left_sample(index : Int32) -> Double {
  match compiled_stereo_topology_edit.graph() {
    Some(proof) => @slot.checked_sample(index, proof.topology.output().left())
    None => 0.0
  }
}

///|
/// Read one sample from the most recent stereo topology-edit browser right block.
#export_name("compiled_stereo_topology_edit_right_sample")
pub fn compiled_stereo_topology_edit_right_sample(index : Int32) -> Double {
  match compiled_stereo_topology_edit.graph() {
    Some(proof) => @slot.checked_sample(index, proof.topology.output().right())
    None => 0.0
  }
}

///|
fn reset_compiled_stereo_topology_edit_graph() -> Unit {
  compiled_stereo_topology_edit.reset()
  stereo_topo_edit.level = 1.0
  clear_browser_error()
}
