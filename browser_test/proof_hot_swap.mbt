///|
const BROWSER_HOT_SWAP_OLD_CONSTANT : Double = 0.25

///|
const BROWSER_HOT_SWAP_NEW_CONSTANT : Double = 0.75

///|
const BROWSER_HOT_SWAP_CROSSFADE_SAMPLES : Int32 = 128

///|
fn queue_hot_swap(
  slot : GraphSlot[@moondsp.PatchRuntime[String]],
  replacement : @moondsp.Patch[String],
  context~ : String,
) -> Bool {
  guard slot.graph() is Some(hot_swap) else {
    return set_browser_not_initialized(context)
  }
  try
    hot_swap.swap(
      replacement,
      crossfade_samples=BROWSER_HOT_SWAP_CROSSFADE_SAMPLES,
    )
  catch {
    RecompileRejected(error) => set_browser_compile_error(context, error)
    error => set_browser_topology_queue_error(context, error)
  } noraise {
    _ => {
      clear_browser_error()
      true
    }
  }
}

///|
fn process_hot_swap_slot(
  slot : GraphSlot[@moondsp.PatchRuntime[String]],
  sample_rate : Double,
  block_size : Int32,
  context~ : String,
) -> Bool {
  guard slot.ensure(sample_rate, block_size) is Some(hot_swap) else {
    return set_browser_init_error(context, slot.failure())
  }
  hot_swap.process()
  clear_browser_error()
  true
}

// ---------------------------------------------------------------------------
// Mono hot-swap proof
// ---------------------------------------------------------------------------

///|
let compiled_hot_swap : GraphSlot[@moondsp.PatchRuntime[String]] = GraphSlot(compile=fn(
  ctx,
) raise {
  let active : @moondsp.Patch[String] = try! @moondsp.Patch::build(b => {
    b.constant(BROWSER_HOT_SWAP_OLD_CONSTANT)
  })
  @moondsp.PatchRuntime(active, ctx, channels=Mono)
})

///|
/// Initialize the browser proof graph that runs through `PatchRuntime`.
#export_name("init_compiled_hot_swap_graph")
pub fn init_compiled_hot_swap_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  init_graph_slot(
    compiled_hot_swap, "compiled_hot_swap.init", sample_rate, block_size,
  )
}

///|
/// Queue the fixed browser hot-swap replacement graph.
#export_name("queue_compiled_hot_swap")
pub fn queue_compiled_hot_swap() -> Bool {
  let replacement : @moondsp.Patch[String] = try! @moondsp.Patch::build(b => {
    b.constant(BROWSER_HOT_SWAP_NEW_CONSTANT)
  })
  queue_hot_swap(
    compiled_hot_swap,
    replacement,
    context="compiled_hot_swap.queue",
  )
}

///|
/// Run one render quantum through the browser proof `PatchRuntime` graph.
#export_name("process_compiled_hot_swap_block")
pub fn process_compiled_hot_swap_block(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  process_hot_swap_slot(
    compiled_hot_swap,
    sample_rate,
    block_size,
    context="compiled_hot_swap.process",
  )
}

///|
/// Read one sample from the most recent hot-swap browser output block.
#export_name("compiled_hot_swap_output_sample")
pub fn compiled_hot_swap_output_sample(index : Int32) -> Double {
  match compiled_hot_swap.graph() {
    Some(hot_swap) => checked_sample(index, hot_swap.output().left())
    None => 0.0
  }
}

///|
fn reset_compiled_hot_swap_graph() -> Unit {
  compiled_hot_swap.reset()
  clear_browser_error()
}

// ---------------------------------------------------------------------------
// Stereo hot-swap proof
// ---------------------------------------------------------------------------

///|
let compiled_stereo_hot_swap : GraphSlot[@moondsp.PatchRuntime[String]] = GraphSlot(compile=fn(
    ctx,
  ) raise {
    let active : @moondsp.Patch[String] = try! @moondsp.Patch::build_stereo(b => {
      b.constant(BROWSER_HOT_SWAP_OLD_CONSTANT).pan(0.0)
    })
    @moondsp.PatchRuntime(active, ctx, channels=Stereo)
  },
)

///|
/// Initialize the browser proof graph that runs through a stereo `PatchRuntime`.
#export_name("init_compiled_stereo_hot_swap_graph")
pub fn init_compiled_stereo_hot_swap_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  init_graph_slot(
    compiled_stereo_hot_swap, "compiled_stereo_hot_swap.init", sample_rate, block_size,
  )
}

///|
/// Queue the fixed browser stereo hot-swap replacement graph.
#export_name("queue_compiled_stereo_hot_swap")
pub fn queue_compiled_stereo_hot_swap() -> Bool {
  let replacement : @moondsp.Patch[String] = try! @moondsp.Patch::build_stereo(b => {
    b.constant(BROWSER_HOT_SWAP_NEW_CONSTANT).pan(0.0)
  })
  queue_hot_swap(
    compiled_stereo_hot_swap,
    replacement,
    context="compiled_stereo_hot_swap.queue",
  )
}

///|
/// Run one render quantum through the browser proof stereo `PatchRuntime` graph.
#export_name("process_compiled_stereo_hot_swap_block")
pub fn process_compiled_stereo_hot_swap_block(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  process_hot_swap_slot(
    compiled_stereo_hot_swap,
    sample_rate,
    block_size,
    context="compiled_stereo_hot_swap.process",
  )
}

///|
/// Read one sample from the most recent stereo hot-swap browser left block.
#export_name("compiled_stereo_hot_swap_left_sample")
pub fn compiled_stereo_hot_swap_left_sample(index : Int32) -> Double {
  match compiled_stereo_hot_swap.graph() {
    Some(hot_swap) => checked_sample(index, hot_swap.output().left())
    None => 0.0
  }
}

///|
/// Read one sample from the most recent stereo hot-swap browser right block.
#export_name("compiled_stereo_hot_swap_right_sample")
pub fn compiled_stereo_hot_swap_right_sample(index : Int32) -> Double {
  match compiled_stereo_hot_swap.graph() {
    Some(hot_swap) => checked_sample(index, hot_swap.output().right())
    None => 0.0
  }
}

///|
fn reset_compiled_stereo_hot_swap_graph() -> Unit {
  compiled_stereo_hot_swap.reset()
  clear_browser_error()
}
