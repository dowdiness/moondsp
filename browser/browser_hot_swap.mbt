///|
let compiled_hot_swap : GraphSlot[@moondsp.DspHotSwap[String]] = GraphSlot(compile=fn(
  ctx,
) raise {
  let active = compile_graph(
    try! @moondsp.GraphDocument::of([
      ("constant", @moondsp.DspNode::constant(BROWSER_HOT_SWAP_OLD_CONSTANT)),
      ("out", @moondsp.DspNode::output("constant")),
    ]),
    [],
    ctx,
    Mono,
  )
  @moondsp.DspHotSwap::from_graph(
    active,
    crossfade_samples=BROWSER_HOT_SWAP_CROSSFADE_SAMPLES,
  )
})

///|
/// Initialize the browser proof graph that runs through `DspHotSwap`.
#export_name("init_compiled_hot_swap_graph")
pub fn init_compiled_hot_swap_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if compiled_hot_swap.ensure(sample_rate, block_size) {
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
  let ctx = match compiled_hot_swap.context.val {
    Some(c) => c
    None => return set_browser_not_initialized("compiled_hot_swap.queue")
  }
  let hot_swap = match compiled_hot_swap.graph.val {
    Some(h) => h
    None => return set_browser_not_initialized("compiled_hot_swap.queue")
  }
  let replacement = compile_graph(
    try! @moondsp.GraphDocument::of([
      ("constant", @moondsp.DspNode::constant(BROWSER_HOT_SWAP_NEW_CONSTANT)),
      ("out", @moondsp.DspNode::output("constant")),
    ]),
    [],
    ctx,
    Mono,
  ) catch {
    error => return set_browser_compile_error("compiled_hot_swap.queue", error)
  }
  try hot_swap.queue_swap(replacement) catch {
    error => set_browser_hot_swap_queue_error("compiled_hot_swap.queue", error)
  } noraise {
    _ => {
      clear_browser_error()
      true
    }
  }
}

///|
/// Run one render quantum through the browser proof `DspHotSwap` graph.
#export_name("process_compiled_hot_swap_block")
pub fn process_compiled_hot_swap_block(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if !compiled_hot_swap.ensure(sample_rate, block_size) {
    return set_browser_init_error(
      "compiled_hot_swap.process",
      compiled_hot_swap.failure(),
    )
  }
  let hot_swap = compiled_hot_swap.graph_val()
  hot_swap.process(compiled_hot_swap.ctx_val())
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent hot-swap browser output block.
#export_name("compiled_hot_swap_output_sample")
pub fn compiled_hot_swap_output_sample(index : Int32) -> Double {
  match compiled_hot_swap.graph.val {
    Some(hot_swap) => @slot.checked_sample(index, hot_swap.left())
    None => 0.0
  }
}

///|
fn reset_compiled_hot_swap_graph() -> Unit {
  compiled_hot_swap.reset()
  clear_browser_error()
}
