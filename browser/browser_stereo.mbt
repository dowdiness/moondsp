///|
/// The stereo proof graph and the batch each block stages, its slots
/// resolved once.
priv struct CompiledStereoProof {
  graph : @moondsp.PatchRuntime[String]
  batch : @moondsp.ControlUpdate[String]
  freq : @moondsp.ParamHandle[String]
  gain : @moondsp.ParamHandle[String]
  pan : @moondsp.ParamHandle[String]
  delay : @moondsp.ParamHandle[String]
  cutoff : @moondsp.ParamHandle[String]
}

///|
let compiled_stereo : GraphSlot[CompiledStereoProof] = GraphSlot(compile=fn(
  ctx,
) raise {
  let patch = try! @moondsp.Patch::build_stereo(b => {
    let osc = b
      .sine(b.param("osc", default=BROWSER_COMPILED_DEFAULT_FREQ))
      .gain(BROWSER_COMPILED_OSC_GAIN)
    let base_mix = b.constant(1.0) + osc
    let looped = b.feedback(fb => {
      (base_mix + fb).gain(
        BROWSER_COMPILED_DEFAULT_GAIN,
        bind=@moondsp.ParamBind("feedback_gain"),
      )
    })
    looped
    .pan(BROWSER_COMPILED_DEFAULT_PAN, bind=@moondsp.ParamBind("pan"))
    .delay(
      max_delay=BROWSER_COMPILED_DELAY_CAPACITY.to_double() /
        ctx.sample_rate().hz(),
      delay=0.0,
      delay_bind=@moondsp.ParamBind("delay"),
    )
    .lowpass(
      cutoff_hz=BROWSER_COMPILED_DEFAULT_CUTOFF,
      q=BROWSER_COMPILED_FILTER_Q,
      cutoff_bind=@moondsp.ParamBind("filter"),
    )
    .clip(BROWSER_COMPILED_CLIP_THRESHOLD)
  })
  let graph = @moondsp.PatchRuntime(patch, ctx, channels=Stereo)
  let freq = graph.control("osc").unwrap()
  let gain = graph.control("feedback_gain").unwrap()
  let pan = graph.control("pan").unwrap()
  let delay = graph.control("delay").unwrap()
  let cutoff = graph.control("filter").unwrap()
  {
    graph,
    batch: @moondsp.ControlUpdate(capacity=5),
    freq,
    gain,
    pan,
    delay,
    cutoff,
  }
})

///|
/// Initialize the browser proof graph that runs through a stereo `Dsp`.
#export_name("init_compiled_stereo_graph")
pub fn init_compiled_stereo_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if compiled_stereo.ensure(sample_rate, block_size) is Some(_) {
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
  guard compiled_stereo.ensure(sample_rate, block_size) is Some(proof) else {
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
  let batch = proof.batch
  batch.clear()
  ignore(batch.set(proof.freq, freq))
  ignore(batch.set(proof.gain, gain))
  ignore(batch.set(proof.pan, pan))
  ignore(batch.set(proof.delay, delay_samples / sample_rate))
  ignore(batch.set(proof.cutoff, cutoff))
  if !(proof.graph.apply(batch) is Applied) {
    return set_browser_control_error(
      "compiled_stereo.process",
      proof.graph.last_rejection(),
    )
  }
  proof.graph.process()
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent compiled stereo left block.
#export_name("compiled_stereo_left_sample")
pub fn compiled_stereo_left_sample(index : Int32) -> Double {
  match compiled_stereo.graph() {
    Some(proof) => @slot.checked_sample(index, proof.graph.output().left())
    None => 0.0
  }
}

///|
/// Read one sample from the most recent compiled stereo right block.
#export_name("compiled_stereo_right_sample")
pub fn compiled_stereo_right_sample(index : Int32) -> Double {
  match compiled_stereo.graph() {
    Some(proof) => @slot.checked_sample(index, proof.graph.output().right())
    None => 0.0
  }
}

///|
fn reset_compiled_stereo_graph() -> Unit {
  compiled_stereo.reset()
  clear_browser_error()
}
