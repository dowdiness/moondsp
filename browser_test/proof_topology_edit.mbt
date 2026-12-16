///|
const BROWSER_TOPOLOGY_EDIT_INSERTED_GAIN : Double = 0.5

///|
const BROWSER_TOPOLOGY_EDIT_CROSSFADE_SAMPLES : Int32 = 1024

///|
const BROWSER_STEREO_TOPOLOGY_EDIT_OLD_PAN : Double = 0.0

///|
const BROWSER_STEREO_TOPOLOGY_EDIT_NEW_PAN : Double = 1.0

///|
const BROWSER_STEREO_TOPOLOGY_EDIT_CROSSFADE_SAMPLES : Int32 = 128

///|
fn queue_topology_swap(
  topology : @moondsp.PatchRuntime[String],
  patch : @moondsp.Patch[String],
  crossfade_samples~ : Int32,
  context~ : String,
) -> Bool {
  try topology.swap(patch, crossfade_samples~) catch {
    error => set_browser_topology_queue_error(context, error)
  } noraise {
    _ => {
      clear_browser_error()
      true
    }
  }
}

///|
fn process_topology_level(
  topology : @moondsp.PatchRuntime[String],
  level : @moondsp.ParamHandle[String],
  value : Double,
  context~ : String,
) -> Bool {
  if !(topology.set_handle(level, value) is Applied) {
    return set_browser_control_error(context, topology.last_rejection())
  }
  topology.process()
  clear_browser_error()
  true
}

// ---------------------------------------------------------------------------
// Mono topology-edit proof
// ---------------------------------------------------------------------------

///|
priv struct TopologyProof {
  topology : @moondsp.PatchRuntime[String]
  level : @moondsp.ParamHandle[String]
  mut gain : Double
  mut inserted : Bool
}

///|
fn topo_edit_baseline_patch(level : Double) -> @moondsp.Patch[String] {
  try! @moondsp.Patch::build(b => b.param("level", default=level))
}

///|
fn topo_edit_inserted_patch(level : Double) -> @moondsp.Patch[String] {
  try! @moondsp.Patch::build(b => {
    b.param("level", default=level).gain(BROWSER_TOPOLOGY_EDIT_INSERTED_GAIN)
  })
}

///|
let compiled_topology_edit : GraphSlot[TopologyProof] = GraphSlot(compile=fn(
  ctx,
) raise {
  let topology = @moondsp.PatchRuntime(
    topo_edit_baseline_patch(BROWSER_COMPILED_DEFAULT_GAIN),
    ctx,
    channels=Mono,
  )
  let level = topology.control("level").unwrap()
  { topology, level, gain: BROWSER_COMPILED_DEFAULT_GAIN, inserted: false, }
})

///|
#export_name("init_compiled_topology_edit_graph")
pub fn init_compiled_topology_edit_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  init_graph_slot(
    compiled_topology_edit, "compiled_topology_edit.init", sample_rate, block_size,
  )
}

///|
#export_name("queue_compiled_topology_edit")
pub fn queue_compiled_topology_edit() -> Bool {
  guard compiled_topology_edit.graph() is Some(proof) else {
    return set_browser_not_initialized("compiled_topology_edit.queue")
  }
  if proof.inserted {
    return set_browser_error(
      TopologyQueue,
      "compiled_topology_edit.queue: insert already queued",
    )
  }
  if queue_topology_swap(
      proof.topology,
      topo_edit_inserted_patch(proof.gain),
      crossfade_samples=BROWSER_TOPOLOGY_EDIT_CROSSFADE_SAMPLES,
      context="compiled_topology_edit.queue",
    ) {
    proof.inserted = true
    true
  } else {
    false
  }
}

///|
#export_name("queue_compiled_topology_delete_edit")
pub fn queue_compiled_topology_delete_edit() -> Bool {
  guard compiled_topology_edit.graph() is Some(proof) else {
    return set_browser_not_initialized("compiled_topology_delete.queue")
  }
  if !proof.inserted {
    return set_browser_error(
      TopologyQueue,
      "compiled_topology_delete.queue: no inserted node to delete",
    )
  }
  if queue_topology_swap(
      proof.topology,
      topo_edit_baseline_patch(proof.gain),
      crossfade_samples=BROWSER_TOPOLOGY_EDIT_CROSSFADE_SAMPLES,
      context="compiled_topology_delete.queue",
    ) {
    proof.inserted = false
    true
  } else {
    false
  }
}

///|
#export_name("set_compiled_topology_edit_gain")
pub fn set_compiled_topology_edit_gain(gain : Double) -> Bool {
  guard compiled_topology_edit.graph() is Some(proof) else {
    return set_browser_not_initialized("compiled_topology_edit.set_gain")
  }
  proof.gain = gain
  clear_browser_error()
  true
}

///|
#export_name("process_compiled_topology_edit_block")
pub fn process_compiled_topology_edit_block(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  guard compiled_topology_edit.ensure(sample_rate, block_size) is Some(proof) else {
    return set_browser_init_error(
      "compiled_topology_edit.process",
      compiled_topology_edit.failure(),
    )
  }
  process_topology_level(
    proof.topology,
    proof.level,
    proof.gain,
    context="compiled_topology_edit.process",
  )
}

///|
#export_name("compiled_topology_edit_output_sample")
pub fn compiled_topology_edit_output_sample(index : Int32) -> Double {
  match compiled_topology_edit.graph() {
    Some(proof) => checked_sample(index, proof.topology.output().left())
    None => 0.0
  }
}

///|
fn reset_compiled_topology_edit_graph() -> Unit {
  compiled_topology_edit.reset()
  clear_browser_error()
}

// ---------------------------------------------------------------------------
// Stereo topology-edit proof
// ---------------------------------------------------------------------------

///|
priv struct StereoTopologyProof {
  topology : @moondsp.PatchRuntime[String]
  level : @moondsp.ParamHandle[String]
  mut level_value : Double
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
  { topology, level, level_value: 1.0, }
})

///|
#export_name("init_compiled_stereo_topology_edit_graph")
pub fn init_compiled_stereo_topology_edit_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  init_graph_slot(
    compiled_stereo_topology_edit, "compiled_stereo_topology_edit.init", sample_rate,
    block_size,
  )
}

///|
#export_name("queue_compiled_stereo_topology_edit")
pub fn queue_compiled_stereo_topology_edit() -> Bool {
  guard compiled_stereo_topology_edit.graph() is Some(proof) else {
    return set_browser_not_initialized("compiled_stereo_topology_edit.queue")
  }
  queue_topology_swap(
    proof.topology,
    stereo_topo_edit_patch(
      proof.level_value,
      BROWSER_STEREO_TOPOLOGY_EDIT_NEW_PAN,
    ),
    crossfade_samples=BROWSER_STEREO_TOPOLOGY_EDIT_CROSSFADE_SAMPLES,
    context="compiled_stereo_topology_edit.queue",
  )
}

///|
#export_name("set_compiled_stereo_topology_edit_level")
pub fn set_compiled_stereo_topology_edit_level(level : Double) -> Bool {
  guard compiled_stereo_topology_edit.graph() is Some(proof) else {
    return set_browser_not_initialized(
      "compiled_stereo_topology_edit.set_level",
    )
  }
  proof.level_value = level
  clear_browser_error()
  true
}

///|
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
  process_topology_level(
    proof.topology,
    proof.level,
    proof.level_value,
    context="compiled_stereo_topology_edit.process",
  )
}

///|
#export_name("compiled_stereo_topology_edit_left_sample")
pub fn compiled_stereo_topology_edit_left_sample(index : Int32) -> Double {
  match compiled_stereo_topology_edit.graph() {
    Some(proof) => checked_sample(index, proof.topology.output().left())
    None => 0.0
  }
}

///|
#export_name("compiled_stereo_topology_edit_right_sample")
pub fn compiled_stereo_topology_edit_right_sample(index : Int32) -> Double {
  match compiled_stereo_topology_edit.graph() {
    Some(proof) => checked_sample(index, proof.topology.output().right())
    None => 0.0
  }
}

///|
fn reset_compiled_stereo_topology_edit_graph() -> Unit {
  compiled_stereo_topology_edit.reset()
  clear_browser_error()
}
