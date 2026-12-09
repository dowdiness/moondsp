///|
/// The stereo proof graph and the batch each block stages, its slots
/// resolved once.
priv struct CompiledStereoProof {
  graph : @moondsp.AudioPatch[String]
  batch : @moondsp.ControlUpdate[String]
  freq : @moondsp.ControlSlot
  gain : @moondsp.ControlSlot
  pan : @moondsp.ControlSlot
  delay : @moondsp.ControlSlot
  cutoff : @moondsp.ControlSlot
}

///|
let compiled_stereo : GraphSlot[CompiledStereoProof] = GraphSlot(compile=fn(
  ctx,
) raise {
  let graph = compile_graph(
    try! @moondsp.GraphDocument::of([
      ("constant", @moondsp.DspNode::constant(1.0)),
      (
        "osc",
        @moondsp.DspNode::oscillator(
          @moondsp.Waveform::Sine,
          BROWSER_COMPILED_DEFAULT_FREQ,
        ),
      ),
      ("osc_gain", @moondsp.DspNode::gain("osc", BROWSER_COMPILED_OSC_GAIN)),
      ("base_mix", @moondsp.DspNode::mix("constant", "osc_gain")),
      ("feedback_mix", @moondsp.DspNode::mix("base_mix", "feedback_gain")),
      (
        "feedback_gain",
        @moondsp.DspNode::gain("feedback_mix", BROWSER_COMPILED_DEFAULT_GAIN),
      ),
      (
        "pan",
        @moondsp.DspNode::pan("feedback_gain", BROWSER_COMPILED_DEFAULT_PAN),
      ),
      (
        "delay",
        @moondsp.DspNode::delay(
          input="pan",
          max_delay=BROWSER_COMPILED_DELAY_CAPACITY.to_double() /
            ctx.sample_rate().hz(),
          delay=0.0,
        ),
      ),
      (
        "filter",
        @moondsp.DspNode::biquad(
          input="delay",
          mode=@moondsp.BiquadMode::LowPass,
          cutoff_hz=BROWSER_COMPILED_DEFAULT_CUTOFF,
          q=BROWSER_COMPILED_FILTER_Q,
        ),
      ),
      (
        "clip",
        @moondsp.DspNode::clip("filter", BROWSER_COMPILED_CLIP_THRESHOLD),
      ),
      ("out", @moondsp.DspNode::output("clip")),
    ]),
    [
      ("osc", Frequency),
      ("feedback_gain", Amount),
      ("pan", Position),
      ("delay", DelayTime),
      ("filter", Cutoff),
    ],
    ctx,
    Stereo,
  )
  let freq = graph.slot("osc").unwrap()
  let gain = graph.slot("feedback_gain").unwrap()
  let pan = graph.slot("pan").unwrap()
  let delay = graph.slot("delay").unwrap()
  let cutoff = graph.slot("filter").unwrap()
  { graph, batch: @moondsp.ControlUpdate(5), freq, gain, pan, delay, cutoff, }
})

///|
/// Initialize the browser proof graph that runs through a stereo `Dsp`.
#export_name("init_compiled_stereo_graph")
pub fn init_compiled_stereo_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if compiled_stereo.ensure(sample_rate, block_size) {
    clear_browser_error()
    true
  } else {
    set_browser_init_error("compiled_stereo.init", compiled_stereo.failure())
  }
}

///|
/// Run one render quantum through the browser proof stereo `Dsp` graph.
#export_name("process_compiled_stereo_block")
pub fn process_compiled_stereo_block(
  freq : Double,
  gain : Double,
  pan : Double,
  delay_samples : Double,
  cutoff : Double,
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if !compiled_stereo.ensure(sample_rate, block_size) {
    return set_browser_init_error(
      "compiled_stereo.process",
      compiled_stereo.failure(),
    )
  }
  guard is_feedback_gain(gain) else {
    return set_browser_error_detail(
      BROWSER_ERROR_RUNTIME_CONTROL,
      "compiled_stereo.process",
      "loop gain \{gain} outside 0..\{BROWSER_COMPILED_MAX_FEEDBACK_GAIN}",
    )
  }
  let proof = compiled_stereo.graph_val()
  let batch = proof.batch
  batch.clear()
  batch.set(proof.freq, freq)
  batch.set(proof.gain, gain)
  batch.set(proof.pan, pan)
  batch.set(proof.delay, delay_samples / sample_rate)
  batch.set(proof.cutoff, cutoff)
  if !(proof.graph.apply(batch) is Applied) {
    return set_browser_control_error(
      "compiled_stereo.process",
      proof.graph.last_rejection(),
    )
  }
  proof.graph.process(compiled_stereo.ctx_val())
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent compiled stereo left block.
#export_name("compiled_stereo_left_sample")
pub fn compiled_stereo_left_sample(index : Int32) -> Double {
  match compiled_stereo.graph.val {
    Some(proof) => @slot.checked_sample(index, proof.graph.left())
    None => 0.0
  }
}

///|
/// Read one sample from the most recent compiled stereo right block.
#export_name("compiled_stereo_right_sample")
pub fn compiled_stereo_right_sample(index : Int32) -> Double {
  match compiled_stereo.graph.val {
    Some(proof) => @slot.checked_sample(index, proof.graph.right())
    None => 0.0
  }
}

///|
fn reset_compiled_stereo_graph() -> Unit {
  compiled_stereo.reset()
  clear_browser_error()
}
