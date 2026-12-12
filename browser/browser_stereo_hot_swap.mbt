///|
let compiled_stereo_hot_swap : GraphSlot[@moondsp.PatchRuntime[String]] = GraphSlot(compile=fn(
    ctx,
  ) raise {
    let active : @moondsp.Patch[String] = try! @moondsp.Patch::build_stereo(b => {
      b.constant(BROWSER_STEREO_HOT_SWAP_OLD_CONSTANT).pan(0.0)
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
  if compiled_stereo_hot_swap.ensure(sample_rate, block_size) is Some(_) {
    clear_browser_error()
    true
  } else {
    set_browser_init_error(
      "compiled_stereo_hot_swap.init",
      compiled_stereo_hot_swap.failure(),
    )
  }
}

///|
/// Queue the fixed browser stereo hot-swap replacement graph.
#export_name("queue_compiled_stereo_hot_swap")
pub fn queue_compiled_stereo_hot_swap() -> Bool {
  let hot_swap = match compiled_stereo_hot_swap.graph() {
    Some(h) => h
    None => return set_browser_not_initialized("compiled_stereo_hot_swap.queue")
  }
  let replacement : @moondsp.Patch[String] = try! @moondsp.Patch::build_stereo(b => {
    b.constant(BROWSER_STEREO_HOT_SWAP_NEW_CONSTANT).pan(0.0)
  })
  try
    hot_swap.swap(
      replacement,
      crossfade_samples=BROWSER_STEREO_HOT_SWAP_CROSSFADE_SAMPLES,
    )
  catch {
    RecompileRejected(error) =>
      set_browser_compile_error("compiled_stereo_hot_swap.queue", error)
    error =>
      set_browser_topology_queue_error("compiled_stereo_hot_swap.queue", error)
  } noraise {
    _ => {
      clear_browser_error()
      true
    }
  }
}

///|
/// Run one render quantum through the browser proof stereo `PatchRuntime` graph.
#export_name("process_compiled_stereo_hot_swap_block")
pub fn process_compiled_stereo_hot_swap_block(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  guard compiled_stereo_hot_swap.ensure(sample_rate, block_size)
    is Some(hot_swap) else {
    return set_browser_init_error(
      "compiled_stereo_hot_swap.process",
      compiled_stereo_hot_swap.failure(),
    )
  }
  hot_swap.process()
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent stereo hot-swap browser left block.
#export_name("compiled_stereo_hot_swap_left_sample")
pub fn compiled_stereo_hot_swap_left_sample(index : Int32) -> Double {
  match compiled_stereo_hot_swap.graph() {
    Some(hot_swap) => @slot.checked_sample(index, hot_swap.output().left())
    None => 0.0
  }
}

///|
/// Read one sample from the most recent stereo hot-swap browser right block.
#export_name("compiled_stereo_hot_swap_right_sample")
pub fn compiled_stereo_hot_swap_right_sample(index : Int32) -> Double {
  match compiled_stereo_hot_swap.graph() {
    Some(hot_swap) => @slot.checked_sample(index, hot_swap.output().right())
    None => 0.0
  }
}

///|
fn reset_compiled_stereo_hot_swap_graph() -> Unit {
  compiled_stereo_hot_swap.reset()
  clear_browser_error()
}
