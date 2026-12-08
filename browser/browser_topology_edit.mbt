///|
let topo_edit_gain : @ref.Ref[Double] = Ref(BROWSER_COMPILED_DEFAULT_GAIN)

///|
let topo_edit_inserted : @ref.Ref[Bool] = Ref(false)

///|
/// Inserts so far, naming each inserted node: a deleted name cannot return.
let topo_edit_insertions : @ref.Ref[Int32] = Ref(0)

///|
fn topo_edit_inserted_name() -> String {
  "inserted_gain_\{topo_edit_insertions.val}"
}

///|
/// The topology proof controller, its level slot resolved once.
priv struct TopologyProof {
  topology : @moondsp.DspTopologyController[String]
  level : @moondsp.ControlSlot
}

///|
let compiled_topology_edit : GraphSlot[TopologyProof] = GraphSlot(compile=fn(
  ctx,
) raise {
  let topology = @moondsp.DspTopologyController::from_document(
    try! @moondsp.GraphDocument::of([
      ("level", @moondsp.DspNode::constant(BROWSER_COMPILED_DEFAULT_GAIN)),
      ("out", @moondsp.DspNode::output("level")),
    ]),
    node_params([("level", Value)]),
    ctx,
    crossfade_samples=BROWSER_TOPOLOGY_EDIT_CROSSFADE_SAMPLES,
    channels=Mono,
  )
  let level = topology.slot("level").unwrap()
  { topology, level, }
})

///|
/// Initialize the browser proof graph that runs through
/// `DspTopologyController`.
#export_name("init_compiled_topology_edit_graph")
pub fn init_compiled_topology_edit_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if compiled_topology_edit.ensure(sample_rate, block_size, on_rebuild=() => {
      topo_edit_inserted.val = false
    }) {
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
  let topology = match compiled_topology_edit.graph.val {
    Some(proof) => proof.topology
    None => return set_browser_not_initialized("compiled_topology_edit.queue")
  }
  if topo_edit_inserted.val {
    return set_browser_error(
      BROWSER_ERROR_TOPOLOGY_QUEUE,
      "compiled_topology_edit.queue: insert already queued",
    )
  }
  topo_edit_insertions.val += 1
  let inserted = topo_edit_inserted_name()
  try
    topology.queue_topology_edits([
      @moondsp.GraphTopologyEdit::Insert(
        inserted,
        @moondsp.DspNode::gain("level", BROWSER_TOPOLOGY_EDIT_INSERTED_GAIN),
      ),
      @moondsp.GraphTopologyEdit::Replace(
        "out",
        @moondsp.DspNode::output(inserted),
      ),
    ])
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
  let topology = match compiled_topology_edit.graph.val {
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
    topology.queue_topology_edit(
      @moondsp.GraphTopologyEdit::Delete(topo_edit_inserted_name()),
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
  if compiled_topology_edit.graph.val is None {
    return set_browser_not_initialized("compiled_topology_edit.set_gain")
  }
  topo_edit_gain.val = gain
  clear_browser_error()
  true
}

///|
/// Run one render quantum through the browser proof
/// `DspTopologyController` graph.
#export_name("process_compiled_topology_edit_block")
pub fn process_compiled_topology_edit_block(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if !compiled_topology_edit.ensure(sample_rate, block_size, on_rebuild=() => {
      topo_edit_inserted.val = false
    }) {
    return set_browser_init_error(
      "compiled_topology_edit.process",
      compiled_topology_edit.failure(),
    )
  }
  let proof = compiled_topology_edit.graph_val()
  let topology = proof.topology
  if topology.write(proof.level, topo_edit_gain.val) is Some(_) {
    return set_browser_control_error(
      "compiled_topology_edit.process",
      topology.last_rejection(),
    )
  }
  topology.process(compiled_topology_edit.ctx_val())
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent topology-edit browser output block.
#export_name("compiled_topology_edit_output_sample")
pub fn compiled_topology_edit_output_sample(index : Int32) -> Double {
  match compiled_topology_edit.graph.val {
    Some(proof) => @slot.checked_sample(index, proof.topology.left())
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
