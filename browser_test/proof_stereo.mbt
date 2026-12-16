///|
const BROWSER_COMPILED_DEFAULT_FREQ : Double = 440.0

///|
const BROWSER_COMPILED_DEFAULT_GAIN : Double = 0.3

///|
const BROWSER_COMPILED_CLIP_THRESHOLD : Double = 0.95

///|
const BROWSER_COMPILED_DEFAULT_PAN : Double = 0.0

///|
const BROWSER_COMPILED_DEFAULT_CUTOFF : Double = 1800.0

///|
const BROWSER_COMPILED_FILTER_Q : Double = 0.707

///|
const BROWSER_COMPILED_DELAY_CAPACITY : Int32 = 128

///|
const BROWSER_COMPILED_OSC_GAIN : Double = 0.2

///|
const BROWSER_COMPILED_MAX_FEEDBACK_GAIN : Double = 0.95

///|
/// Whether the stereo feedback loop stays stable at loop gain `gain`.
fn is_feedback_gain(gain : Double) -> Bool {
  gain >= 0.0 && gain <= BROWSER_COMPILED_MAX_FEEDBACK_GAIN
}

///|
priv struct StereoProofToggle {
  mut force_init_failure : Bool
}

///|
let stereo_proof_toggle : StereoProofToggle = { force_init_failure: false, }

///|
/// Force `init_compiled_stereo_graph` to fail so browser tests can verify the
/// mono fallback path without building a separate wasm module.
#export_name("set_force_stereo_init_failure")
pub fn set_force_stereo_init_failure(force : Bool) -> Unit {
  stereo_proof_toggle.force_init_failure = force
}

///|
/// The stereo proof graph and the batch each block stages, its slots
/// resolved once.
priv struct CompiledStereoProof {
  graph : @moondsp.PatchRuntime[String]
  batch : @moondsp.ControlBatch[String]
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
        b.bind("feedback_gain", default=BROWSER_COMPILED_DEFAULT_GAIN),
      )
    })
    looped
    .pan(b.bind("pan", default=BROWSER_COMPILED_DEFAULT_PAN))
    .delay(
      max_delay_s=BROWSER_COMPILED_DELAY_CAPACITY.to_double() /
        ctx.sample_rate().hz(),
      delay_s=b.bind("delay", default=0.0),
    )
    .lowpass(
      cutoff_hz=b.bind("filter", default=BROWSER_COMPILED_DEFAULT_CUTOFF),
      q=BROWSER_COMPILED_FILTER_Q,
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
    batch: @moondsp.ControlBatch(capacity=5),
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
  if stereo_proof_toggle.force_init_failure {
    return set_browser_init_error(
      "compiled_stereo.init",
      Some("forced stereo initialization failure"),
    )
  }
  init_graph_slot(
    compiled_stereo, "compiled_stereo.init", sample_rate, block_size,
  )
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
  if stereo_proof_toggle.force_init_failure {
    return set_browser_init_error(
      "compiled_stereo.process",
      Some("forced stereo initialization failure"),
    )
  }
  guard compiled_stereo.ensure(sample_rate, block_size) is Some(proof) else {
    return set_browser_init_error(
      "compiled_stereo.process",
      compiled_stereo.failure(),
    )
  }
  guard is_feedback_gain(gain) else {
    return set_browser_error_detail(
      RuntimeControl,
      "compiled_stereo.process",
      "loop gain \{gain} outside 0..\{BROWSER_COMPILED_MAX_FEEDBACK_GAIN}",
    )
  }
  let batch = proof.batch
  batch
  ..clear()
  ..set(proof.freq, freq)
  ..set(proof.gain, gain)
  ..set(proof.pan, pan)
  ..set(proof.delay, delay_samples / sample_rate)
  .set(proof.cutoff, cutoff)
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
    Some(proof) => checked_sample(index, proof.graph.output().left())
    None => 0.0
  }
}

///|
/// Read one sample from the most recent compiled stereo right block.
#export_name("compiled_stereo_right_sample")
pub fn compiled_stereo_right_sample(index : Int32) -> Double {
  match compiled_stereo.graph() {
    Some(proof) => checked_sample(index, proof.graph.output().right())
    None => 0.0
  }
}

///|
fn reset_compiled_stereo_graph() -> Unit {
  stereo_proof_toggle.force_init_failure = false
  compiled_stereo.reset()
  clear_browser_error()
}
