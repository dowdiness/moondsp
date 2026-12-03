///|
let compiled_stereo : GraphSlot[@moondsp.StereoDsp[String], StereoOut] = GraphSlot(
  output=StereoOut(),
  compile=fn(ctx) {
    compile_stereo(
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
    )
  },
)

///|
/// Initialize the browser proof graph that runs through `StereoDsp`.
pub fn init_compiled_stereo_graph(
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if compiled_stereo.ensure(sample_rate, block_size) {
    clear_browser_error()
    true
  } else {
    set_browser_init_error("compiled_stereo.init")
  }
}

///|
/// Run one render quantum through the browser proof `StereoDsp` graph.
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
    return set_browser_init_error("compiled_stereo.process")
  }
  let graph = compiled_stereo.graph_val()
  // Set each key on its own: a batch literal would allocate every block.
  if graph.set("osc", freq) is Some(error) {
    return set_browser_control_error("compiled_stereo.process", error)
  }
  if graph.set("feedback_gain", bounded_feedback_gain(gain)) is Some(error) {
    return set_browser_control_error("compiled_stereo.process", error)
  }
  if graph.set("pan", pan) is Some(error) {
    return set_browser_control_error("compiled_stereo.process", error)
  }
  if graph.set("delay", delay_samples / sample_rate) is Some(error) {
    return set_browser_control_error("compiled_stereo.process", error)
  }
  if graph.set("filter", cutoff) is Some(error) {
    return set_browser_control_error("compiled_stereo.process", error)
  }
  graph.process(
    compiled_stereo.ctx_val(),
    compiled_stereo.output.left_buf(),
    compiled_stereo.output.right_buf(),
  )
  clear_browser_error()
  true
}

///|
/// Read one sample from the most recent compiled stereo left block.
pub fn compiled_stereo_left_sample(index : Int32) -> Double {
  compiled_stereo.output.left_sample(index)
}

///|
/// Read one sample from the most recent compiled stereo right block.
pub fn compiled_stereo_right_sample(index : Int32) -> Double {
  compiled_stereo.output.right_sample(index)
}

///|
fn reset_compiled_stereo_graph() -> Unit {
  compiled_stereo.reset()
  clear_browser_error()
}
