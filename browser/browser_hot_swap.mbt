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
  if compiled_hot_swap.ensure(sample_rate, block_size) is Some(_) {
    clear_browser_error()
    true
  } else {
    set_browser_init_error(
      "compiled_hot_swap.init",
      compiled_hot_swap.failure(),
    )
  }
}

///|
/// Queue the fixed browser hot-swap replacement graph.
#export_name("queue_compiled_hot_swap")
pub fn queue_compiled_hot_swap() -> Bool {
  let hot_swap = match compiled_hot_swap.graph() {
    Some(h) => h
    None => return set_browser_not_initialized("compiled_hot_swap.queue")
  }
  let replacement : @moondsp.Patch[String] = try! @moondsp.Patch::build(b => {
    b.constant(BROWSER_HOT_SWAP_NEW_CONSTANT)
  })
  try
    hot_swap.swap(
      replacement,
      crossfade_samples=BROWSER_HOT_SWAP_CROSSFADE_SAMPLES,
    )
  catch {
    RecompileRejected(error) =>
      set_browser_compile_error("compiled_hot_swap.queue", error)
    error => set_browser_topology_queue_error("compiled_hot_swap.queue", error)
  } noraise {
    _ => {
      clear_browser_error()
      true
    }
  }
}

///|
/// Run one render quantum through the browser proof `PatchRuntime` graph.
#export_name("process_compiled_hot_swap_block")
pub fn process_compiled_hot_swap_block(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  guard compiled_hot_swap.ensure(sample_rate, block_size) is Some(hot_swap) else {
    return set_browser_init_error(
      "compiled_hot_swap.process",
      compiled_hot_swap.failure(),
    )
  }
  hot_swap.process()
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent hot-swap browser output block.
#export_name("compiled_hot_swap_output_sample")
pub fn compiled_hot_swap_output_sample(index : Int32) -> Double {
  match compiled_hot_swap.graph() {
    Some(hot_swap) => @slot.checked_sample(index, hot_swap.output().left())
    None => 0.0
  }
}

///|
fn reset_compiled_hot_swap_graph() -> Unit {
  compiled_hot_swap.reset()
  clear_browser_error()
}
