///|
let compiled_stereo_hot_swap : GraphSlot[@moondsp.StereoDspHotSwap, StereoOut] = GraphSlot(
  output=StereoOut(),
  compile=fn(ctx) {
    match
      @moondsp.StereoDsp::compile(
        @moondsp.AnalyzedGraph::analyze(
          try! @moondsp.GraphDocument::of([
            (
              "constant",
              @moondsp.DspNode::constant(BROWSER_STEREO_HOT_SWAP_OLD_CONSTANT),
            ),
            ("pan", @moondsp.DspNode::pan("constant", 0.0)),
            ("out", @moondsp.DspNode::stereo_output("pan")),
          ]),
        ),
        ctx,
      ) {
      Some(active) =>
        Some(
          @moondsp.StereoDspHotSwap::from_graph(
            active,
            crossfade_samples=BROWSER_STEREO_HOT_SWAP_CROSSFADE_SAMPLES,
          ),
        )
      None => None
    }
  },
)

///|
/// Initialize the browser proof graph that runs through `StereoDspHotSwap`.
pub fn init_compiled_stereo_hot_swap_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if compiled_stereo_hot_swap.ensure(sample_rate, block_size) {
    clear_browser_error()
    true
  } else {
    set_browser_init_error("compiled_stereo_hot_swap.init")
  }
}

///|
/// Queue the fixed browser stereo hot-swap replacement graph.
pub fn queue_compiled_stereo_hot_swap() -> Bool {
  let ctx = match compiled_stereo_hot_swap.context.val {
    Some(c) => c
    None => return set_browser_not_initialized("compiled_stereo_hot_swap.queue")
  }
  let hot_swap = match compiled_stereo_hot_swap.graph.val {
    Some(h) => h
    None => return set_browser_not_initialized("compiled_stereo_hot_swap.queue")
  }
  let replacement = match
    @moondsp.StereoDsp::compile(
      @moondsp.AnalyzedGraph::analyze(
        try! @moondsp.GraphDocument::of([
          (
            "constant",
            @moondsp.DspNode::constant(BROWSER_STEREO_HOT_SWAP_NEW_CONSTANT),
          ),
          ("pan", @moondsp.DspNode::pan("constant", 0.0)),
          ("out", @moondsp.DspNode::stereo_output("pan")),
        ]),
      ),
      ctx,
    ) {
    Some(r) => r
    None => return set_browser_compile_error("compiled_stereo_hot_swap.queue")
  }
  match hot_swap.queue_swap(replacement) {
    Ok(_) => {
      clear_browser_error()
      true
    }
    Err(error) =>
      set_browser_hot_swap_queue_error("compiled_stereo_hot_swap.queue", error)
  }
}

///|
/// Run one render quantum through the browser proof `StereoDspHotSwap` graph.
pub fn process_compiled_stereo_hot_swap_block(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if !compiled_stereo_hot_swap.ensure(sample_rate, block_size) {
    return set_browser_init_error("compiled_stereo_hot_swap.process")
  }
  let hot_swap = compiled_stereo_hot_swap.graph_val()
  hot_swap.process(
    compiled_stereo_hot_swap.ctx_val(),
    compiled_stereo_hot_swap.output.left_buf(),
    compiled_stereo_hot_swap.output.right_buf(),
  )
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent stereo hot-swap browser left block.
pub fn compiled_stereo_hot_swap_left_sample(index : Int32) -> Double {
  compiled_stereo_hot_swap.output.left_sample(index)
}

///|
/// Read one sample from the most recent stereo hot-swap browser right block.
pub fn compiled_stereo_hot_swap_right_sample(index : Int32) -> Double {
  compiled_stereo_hot_swap.output.right_sample(index)
}

///|
fn reset_compiled_stereo_hot_swap_graph() -> Unit {
  compiled_stereo_hot_swap.reset()
  clear_browser_error()
}
