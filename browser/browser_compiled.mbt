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
fn compile_mono(
  document : @moondsp.GraphDocument,
  params : Array[(String, @moondsp.GraphParam)],
  ctx : @moondsp.DspContext,
) -> @moondsp.Dsp[String]? {
  Some(@moondsp.Dsp::compile(bind_params(document, params), ctx)) catch {
    _ => None
  }
}

///|
fn compile_stereo(
  document : @moondsp.GraphDocument,
  params : Array[(String, @moondsp.GraphParam)],
  ctx : @moondsp.DspContext,
) -> @moondsp.StereoDsp[String]? {
  Some(@moondsp.StereoDsp::compile(bind_params(document, params), ctx)) catch {
    _ => None
  }
}

///|
/// The proof graph and the batch each block stages, its slots resolved once.
priv struct CompiledProof {
  graph : @moondsp.Dsp[String]
  batch : @moondsp.ControlBatch[String]
  freq : @moondsp.ControlSlot
  gain : @moondsp.ControlSlot
}

///|
let compiled : GraphSlot[CompiledProof, MonoOut] = GraphSlot(output=MonoOut(), compile=fn(
  ctx,
) {
  guard compile_mono(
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
      [("osc", Frequency), ("gain", Amount)],
      ctx,
    )
    is Some(graph) &&
    graph.slot("osc") is Some(freq) &&
    graph.slot("gain") is Some(gain) else {
    return None
  }
  Some({ graph, batch: @moondsp.ControlBatch(2), freq, gain, })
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
  let proof = compiled.graph_val()
  proof.batch.clear()
  proof.batch.push(proof.freq, freq)
  proof.batch.push(proof.gain, gain)
  if proof.graph.set_all(proof.batch) is Some(_) {
    return set_browser_control_error(
      "compiled.process",
      proof.graph.last_rejection(),
    )
  }
  proof.graph.process(compiled.ctx_val(), compiled.output.get())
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
