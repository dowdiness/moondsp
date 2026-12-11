///|
/// Each node's parameter, keyed by the node's name.
fn node_params(
  params : Array[(String, @moondsp.NodeParam)],
) -> Array[@moondsp.Binding[String]] {
  params.map(param => {
    @moondsp.Binding::param(key=param.0, node=param.0, param=param.1)
  })
}

///|
fn bind_params(
  patch : @moondsp.Patch[Unit],
  params : Array[(String, @moondsp.NodeParam)],
) -> @moondsp.Patch[String] raise @moondsp.PatchError {
  patch.with_controls(node_params(params))
}

///|
/// Compile `patch` with `params` bound, requiring `channels` outputs.
fn compile_graph(
  patch : @moondsp.Patch[Unit],
  params : Array[(String, @moondsp.NodeParam)],
  ctx : @moondsp.DspContext,
  channels : @moondsp.Channels,
) -> @moondsp.AudioPatch[String] raise @moondsp.PatchCompileError {
  @moondsp.AudioPatch(
    // Every caller binds a constant patch by constant names.
    try! bind_params(patch, params),
    ctx,
    channels~,
  )
}

///|
/// The proof graph and the batch each block stages, its slots resolved once.
priv struct CompiledProof {
  graph : @moondsp.AudioPatch[String]
  batch : @moondsp.ControlUpdate[String]
  freq : @moondsp.ParamHandle[String]
  gain : @moondsp.ParamHandle[String]
}

///|
let compiled : GraphSlot[CompiledProof] = GraphSlot(compile=fn(ctx) raise {
  let graph = compile_graph(
    try! @moondsp.Patch([
      (
        "osc",
        @moondsp.Node::oscillator(
          @moondsp.Waveform::Triangle,
          BROWSER_COMPILED_DEFAULT_FREQ,
        ),
      ),
      ("gain", @moondsp.Node::gain("osc", BROWSER_COMPILED_DEFAULT_GAIN)),
      ("clip", @moondsp.Node::clip("gain", BROWSER_COMPILED_CLIP_THRESHOLD)),
      ("out", @moondsp.Node::output("clip")),
    ]),
    [("osc", Frequency), ("gain", Gain)],
    ctx,
    Mono,
  )
  let freq = graph.control("osc").unwrap()
  let gain = graph.control("gain").unwrap()
  { graph, batch: @moondsp.ControlUpdate(capacity=2), freq, gain, }
})

///|
/// Initialize the browser proof graph that runs through `Dsp`.
#export_name("init_compiled_graph")
pub fn init_compiled_graph(sample_rate : Double, block_size : Int32) -> Bool {
  if compiled.ensure(sample_rate, block_size) is Some(_) {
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
  guard compiled.ensure(sample_rate, block_size) is Some(proof) else {
    return set_browser_init_error("compiled.process", compiled.failure())
  }
  proof.batch.clear()
  ignore(proof.batch.set(proof.freq, freq))
  ignore(proof.batch.set(proof.gain, gain))
  if !(proof.graph.apply(proof.batch) is Applied) {
    return set_browser_control_error(
      "compiled.process",
      proof.graph.last_rejection(),
    )
  }
  proof.graph.process()
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent compiled browser output block.
#export_name("compiled_output_sample")
pub fn compiled_output_sample(index : Int32) -> Double {
  match compiled.graph() {
    Some(proof) => @slot.checked_sample(index, proof.graph.left())
    None => 0.0
  }
}

///|
fn reset_compiled_graph() -> Unit {
  compiled.reset()
  clear_browser_error()
}
