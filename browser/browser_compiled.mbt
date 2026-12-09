///|
/// Each node's parameter, keyed by the node's name.
fn node_params(
  params : Array[(String, @moondsp.GraphParam)],
) -> Array[@moondsp.ControlBinding[String]] {
  params.map(param => {
    @moondsp.ControlBinding::graph(key=param.0, node=param.0, param=param.1)
  })
}

///|
fn bind_params(
  document : @moondsp.GraphDocument,
  params : Array[(String, @moondsp.GraphParam)],
) -> @moondsp.BoundTemplate[String] raise @moondsp.ControlBindingError {
  @moondsp.BoundTemplate::of(
    @moondsp.AnalyzedGraph::analyze(document),
    node_params(params),
  )
}

///|
/// Compile `document` with `params` bound, requiring `channels` outputs.
fn compile_graph(
  document : @moondsp.GraphDocument,
  params : Array[(String, @moondsp.GraphParam)],
  ctx : @moondsp.DspContext,
  channels : @moondsp.Channels,
) -> @moondsp.AudioPatch[String] raise @moondsp.PatchCompileError {
  // Every caller binds a constant document by constant names.
  @moondsp.AudioPatch::compile(
    try! bind_params(document, params),
    ctx,
    channels~,
  )
}

///|
/// The proof graph and the batch each block stages, its slots resolved once.
priv struct CompiledProof {
  graph : @moondsp.AudioPatch[String]
  batch : @moondsp.ControlUpdate[String]
  freq : @moondsp.ControlSlot
  gain : @moondsp.ControlSlot
}

///|
let compiled : GraphSlot[CompiledProof] = GraphSlot(compile=fn(ctx) raise {
  let graph = compile_graph(
    try! @moondsp.GraphDocument::of([
      (
        "osc",
        @moondsp.DspNode::oscillator(
          @moondsp.Waveform::Triangle,
          BROWSER_COMPILED_DEFAULT_FREQ,
        ),
      ),
      ("gain", @moondsp.DspNode::gain("osc", BROWSER_COMPILED_DEFAULT_GAIN)),
      ("clip", @moondsp.DspNode::clip("gain", BROWSER_COMPILED_CLIP_THRESHOLD)),
      ("out", @moondsp.DspNode::output("clip")),
    ]),
    [("osc", Frequency), ("gain", Amount)],
    ctx,
    Mono,
  )
  let freq = graph.slot("osc").unwrap()
  let gain = graph.slot("gain").unwrap()
  { graph, batch: @moondsp.ControlUpdate(2), freq, gain, }
})

///|
/// Initialize the browser proof graph that runs through `Dsp`.
#export_name("init_compiled_graph")
pub fn init_compiled_graph(sample_rate : Double, block_size : Int32) -> Bool {
  if compiled.ensure(sample_rate, block_size) {
    clear_browser_error()
    true
  } else {
    set_browser_init_error("compiled.init", compiled.failure())
  }
}

///|
/// Run one render quantum through the browser proof `Dsp` graph.
#export_name("process_compiled_block")
pub fn process_compiled_block(
  freq : Double,
  gain : Double,
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if !compiled.ensure(sample_rate, block_size) {
    return set_browser_init_error("compiled.process", compiled.failure())
  }
  let proof = compiled.graph_val()
  proof.batch.clear()
  proof.batch.set(proof.freq, freq)
  proof.batch.set(proof.gain, gain)
  if !(proof.graph.apply(proof.batch) is Applied) {
    return set_browser_control_error(
      "compiled.process",
      proof.graph.last_rejection(),
    )
  }
  proof.graph.process(compiled.ctx_val())
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent compiled browser output block.
#export_name("compiled_output_sample")
pub fn compiled_output_sample(index : Int32) -> Double {
  match compiled.graph.val {
    Some(proof) => @slot.checked_sample(index, proof.graph.left())
    None => 0.0
  }
}

///|
fn reset_compiled_graph() -> Unit {
  compiled.reset()
  clear_browser_error()
}
