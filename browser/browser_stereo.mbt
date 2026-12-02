///|
let compiled_stereo : GraphSlot[@moondsp.StereoDsp, StereoOut] = GraphSlot(
  output=StereoOut(),
  compile=fn(ctx) {
    @moondsp.StereoDsp::compile(
      @moondsp.AnalyzedGraph::analyze(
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
            @moondsp.DspNode::gain(
              "feedback_mix",
              BROWSER_COMPILED_DEFAULT_GAIN,
            ),
          ),
          (
            "pan",
            @moondsp.DspNode::pan("feedback_gain", BROWSER_COMPILED_DEFAULT_PAN),
          ),
          (
            "delay",
            @moondsp.DspNode::stereo_delay(
              input="pan",
              max_delay=BROWSER_COMPILED_DELAY_CAPACITY.to_double() /
                ctx.sample_rate().hz(),
              delay=0.0,
            ),
          ),
          (
            "filter",
            @moondsp.DspNode::stereo_biquad(
              input="delay",
              mode=@moondsp.BiquadMode::LowPass,
              cutoff_hz=BROWSER_COMPILED_DEFAULT_CUTOFF,
              q=BROWSER_COMPILED_FILTER_Q,
            ),
          ),
          (
            "clip",
            @moondsp.DspNode::stereo_clip(
              input="filter",
              threshold=BROWSER_COMPILED_CLIP_THRESHOLD,
            ),
          ),
          ("out", @moondsp.DspNode::stereo_output("clip")),
        ]),
      ),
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
  match
    graph.apply_controls([
      @moondsp.GraphControl::set_param(
        "osc",
        @moondsp.GraphParamSlot::Value0,
        freq,
      ),
      @moondsp.GraphControl::set_param(
        "feedback_gain",
        @moondsp.GraphParamSlot::Value0,
        bounded_feedback_gain(gain),
      ),
      @moondsp.GraphControl::set_param(
        "pan",
        @moondsp.GraphParamSlot::Value0,
        pan,
      ),
      @moondsp.GraphControl::set_param(
        "delay",
        @moondsp.GraphParamSlot::DelayTime,
        delay_samples / sample_rate,
      ),
      @moondsp.GraphControl::set_param(
        "filter",
        @moondsp.GraphParamSlot::Value0,
        cutoff,
      ),
    ]) {
    Ok(_) => ()
    Err(error) =>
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
