///|
let topo_edit_gain : @ref.Ref[Double] = Ref(BROWSER_COMPILED_DEFAULT_GAIN)

///|
let topo_edit_inserted : @ref.Ref[Bool] = Ref(false)

///|
/// The topology proof controller, its level slot resolved once.
priv struct TopologyProof {
  topology : @moondsp.PatchRuntime[String]
  level : @moondsp.ParamHandle[String]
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
  { topology, level, }
})

///|
/// Initialize the browser proof graph that runs through
/// `PatchRuntime`.
#export_name("init_compiled_topology_edit_graph")
pub fn init_compiled_topology_edit_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if compiled_topology_edit.ensure(sample_rate, block_size, on_rebuild=() => {
      topo_edit_inserted.val = false
    })
    is Some(_) {
    clear_browser_error()
    true
  } else {
    set_browser_init_error(
      "compiled_topology_edit.init",
      compiled_topology_edit.failure(),
    )
  }
}

///|
/// Queue the fixed browser topology edit insertion that appends one gain node
/// before the output.
#export_name("queue_compiled_topology_edit")
pub fn queue_compiled_topology_edit() -> Bool {
  let topology = match compiled_topology_edit.graph() {
    Some(proof) => proof.topology
    None => return set_browser_not_initialized("compiled_topology_edit.queue")
  }
  if topo_edit_inserted.val {
    return set_browser_error(
      BROWSER_ERROR_TOPOLOGY_QUEUE,
      "compiled_topology_edit.queue: insert already queued",
    )
  }
  try
    topology.swap(
      topo_edit_inserted_patch(topo_edit_gain.val),
      crossfade_samples=BROWSER_TOPOLOGY_EDIT_CROSSFADE_SAMPLES,
    )
  catch {
    error =>
      set_browser_topology_queue_error("compiled_topology_edit.queue", error)
  } noraise {
    _ => {
      topo_edit_inserted.val = true
      clear_browser_error()
      true
    }
  }
}

///|
/// Queue the fixed browser topology edit deletion that removes the inserted
/// gain node and returns to the baseline graph.
#export_name("queue_compiled_topology_delete_edit")
pub fn queue_compiled_topology_delete_edit() -> Bool {
  let topology = match compiled_topology_edit.graph() {
    Some(proof) => proof.topology
    None => return set_browser_not_initialized("compiled_topology_delete.queue")
  }
  if !topo_edit_inserted.val {
    return set_browser_error(
      BROWSER_ERROR_TOPOLOGY_QUEUE,
      "compiled_topology_delete.queue: no inserted node to delete",
    )
  }
  try
    topology.swap(
      topo_edit_baseline_patch(topo_edit_gain.val),
      crossfade_samples=BROWSER_TOPOLOGY_EDIT_CROSSFADE_SAMPLES,
    )
  catch {
    error =>
      set_browser_topology_queue_error("compiled_topology_delete.queue", error)
  } noraise {
    _ => {
      topo_edit_inserted.val = false
      clear_browser_error()
      true
    }
  }
}

///|
/// Update the fixed browser topology-edit gain control.
#export_name("set_compiled_topology_edit_gain")
pub fn set_compiled_topology_edit_gain(gain : Double) -> Bool {
  if compiled_topology_edit.graph() is None {
    return set_browser_not_initialized("compiled_topology_edit.set_gain")
  }
  topo_edit_gain.val = gain
  clear_browser_error()
  true
}

///|
/// Run one render quantum through the browser proof
/// `PatchRuntime` graph.
#export_name("process_compiled_topology_edit_block")
pub fn process_compiled_topology_edit_block(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  guard compiled_topology_edit.ensure(sample_rate, block_size, on_rebuild=() => {
      topo_edit_inserted.val = false
    })
    is Some(proof) else {
    return set_browser_init_error(
      "compiled_topology_edit.process",
      compiled_topology_edit.failure(),
    )
  }
  let topology = proof.topology
  if !(topology.set_handle(proof.level, topo_edit_gain.val) is Applied) {
    return set_browser_control_error(
      "compiled_topology_edit.process",
      topology.last_rejection(),
    )
  }
  topology.process()
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent topology-edit browser output block.
#export_name("compiled_topology_edit_output_sample")
pub fn compiled_topology_edit_output_sample(index : Int32) -> Double {
  match compiled_topology_edit.graph() {
    Some(proof) => @slot.checked_sample(index, proof.topology.output().left())
    None => 0.0
  }
}

///|
fn reset_compiled_topology_edit_graph() -> Unit {
  compiled_topology_edit.reset()
  topo_edit_gain.val = BROWSER_COMPILED_DEFAULT_GAIN
  topo_edit_inserted.val = false
  clear_browser_error()
}
