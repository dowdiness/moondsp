///|
let compiled : GraphSlot[@moondsp.Dsp, MonoOut] = GraphSlot(output=MonoOut(), compile=fn(
  ctx,
) {
  @moondsp.Dsp::compile(
    @moondsp.AnalyzedGraph::analyze(
      try! @moondsp.GraphDocument::of([
        (
          "osc",
          @moondsp.DspNode::oscillator(
            @moondsp.Waveform::Triangle,
            BROWSER_COMPILED_DEFAULT_FREQ,
          ),
        ),
        ("gain", @moondsp.DspNode::gain("osc", BROWSER_COMPILED_DEFAULT_GAIN)),
        (
          "clip",
          @moondsp.DspNode::clip("gain", BROWSER_COMPILED_CLIP_THRESHOLD),
        ),
        ("out", @moondsp.DspNode::output("clip")),
      ]),
    ),
    ctx,
  )
})

///|
/// Initialize the browser proof graph that runs through `Dsp`.
pub fn init_compiled_graph(sample_rate : Double, block_size : Int32) -> Bool {
  if compiled.ensure(sample_rate, block_size) {
    clear_browser_error()
    true
  } else {
    set_browser_init_error("compiled.init")
  }
}

///|
/// Run one render quantum through the browser proof `Dsp` graph.
pub fn process_compiled_block(
  freq : Double,
  gain : Double,
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if !compiled.ensure(sample_rate, block_size) {
    return set_browser_init_error("compiled.process")
  }
  let graph = compiled.graph_val()
  match
    graph.apply_controls([
      @moondsp.GraphControl::set_param(
        "osc",
        @moondsp.GraphParamSlot::Value0,
        freq,
      ),
      @moondsp.GraphControl::set_param(
        "gain",
        @moondsp.GraphParamSlot::Value0,
        gain,
      ),
    ]) {
    Ok(_) => ()
    Err(error) => return set_browser_control_error("compiled.process", error)
  }
  graph.process(compiled.ctx_val(), compiled.output.get())
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent compiled browser output block.
pub fn compiled_output_sample(index : Int32) -> Double {
  compiled.output.sample(index)
}

///|
fn reset_compiled_graph() -> Unit {
  compiled.reset()
  clear_browser_error()
}
