///|
const DEMO_NOISE_SEED : UInt32 = 0x6D2B79F5U

///|
priv struct DemoSource {
  oscillator : @moondsp.Oscillator
  noise : @moondsp.Noise
  sample_rate : @moondsp.SampleRate
}

///|
fn DemoSource::DemoSource(sample_rate : @moondsp.SampleRate) -> DemoSource {
  {
    oscillator: @moondsp.Oscillator(),
    noise: @moondsp.Noise(DEMO_NOISE_SEED),
    sample_rate,
  }
}

///|
fn DemoSource::reset(self : DemoSource) -> Unit {
  self.oscillator.reset()
  self.noise.reset(DEMO_NOISE_SEED)
}

///|
fn DemoSource::tick_source(
  self : DemoSource,
  source_id~ : Int32,
  freq_hz~ : Double,
) -> Float {
  let waveform = match source_id {
    1 => @moondsp.Waveform::Saw
    2 => @moondsp.Waveform::Square
    3 => @moondsp.Waveform::Triangle
    4 => return self.noise.tick()
    _ => @moondsp.Waveform::Sine
  }
  let step = @moondsp.PhaseStep::from_hz(freq_hz, self.sample_rate) catch {
    _ => return 0.0
  }
  self.oscillator.tick_waveform(waveform~, step~)
}

///|
priv struct DemoSlot {
  mut source : DemoSource?
}

///|
let demo : DemoSlot = { source: None, }

///|
const BROWSER_TEST_FEEDBACK_FREQ_SCALE : Double = 440.0

///|
const BROWSER_TEST_FEEDBACK_DEFAULT_CONSTANT : Double = 1.0

///|
const BROWSER_TEST_FEEDBACK_DEFAULT_GAIN : Double = 0.3

///|
const BROWSER_TEST_FEEDBACK_CLIP_THRESHOLD : Double = 1.0

///|
/// The mono feedback proof graph and the batch each block stages, its slots
/// resolved once.
priv struct CompiledFeedback {
  graph : @moondsp.PatchRuntime[String]
  batch : @moondsp.ControlBatch[String]
  constant : @moondsp.ParamHandle[String]
  gain : @moondsp.ParamHandle[String]
}

///|
let compiled : GraphSlot[CompiledFeedback] = GraphSlot(compile=fn(ctx) raise {
  let patch = try! @moondsp.Patch::build(b => {
    let constant = b.param(
      "constant",
      default=BROWSER_TEST_FEEDBACK_DEFAULT_CONSTANT,
    )
    b.feedback(prev => {
      (constant + prev)
      .gain(b.bind("gain", default=BROWSER_TEST_FEEDBACK_DEFAULT_GAIN))
      .clip(BROWSER_TEST_FEEDBACK_CLIP_THRESHOLD)
    })
  })
  let graph = @moondsp.PatchRuntime(patch, ctx, channels=Mono)
  let constant = graph.control("constant").unwrap()
  let gain = graph.control("gain").unwrap()
  { graph, batch: @moondsp.ControlBatch(capacity=2), constant, gain, }
})

///|
#export_name("init_demo")
pub fn init_demo(sample_rate : Double) -> Bool {
  let rate = @moondsp.SampleRate(sample_rate) catch {
    error => {
      demo.source = None
      return set_browser_init_error("demo.init", Some("\{error}"))
    }
  }
  demo.source = Some(DemoSource(rate))
  clear_browser_error()
  true
}

///|
#export_name("reset_phase")
pub fn reset_phase() -> Unit {
  if demo.source is Some(source) {
    source.reset()
  }
  reset_compiled_graph()
  reset_compiled_hot_swap_graph()
  reset_compiled_topology_edit_graph()
  reset_compiled_stereo_graph()
  reset_compiled_stereo_hot_swap_graph()
  reset_compiled_stereo_topology_edit_graph()
}

///|
#export_name("tick")
pub fn tick(freq_hz~ : Double) -> Double {
  match demo.source {
    Some(source) => source.tick_source(source_id=0, freq_hz~).to_double()
    None => 0.0
  }
}

///|
#export_name("tick_source")
pub fn tick_source(source_id~ : Int32, freq_hz~ : Double) -> Double {
  match demo.source {
    Some(source) => source.tick_source(source_id~, freq_hz~).to_double()
    None => 0.0
  }
}

///|
#export_name("init_compiled_graph")
pub fn init_compiled_graph(sample_rate : Double, block_size : Int32) -> Bool {
  init_graph_slot(compiled, "compiled.init", sample_rate, block_size)
}

///|
#export_name("process_compiled_block")
pub fn process_compiled_block(
  freq : Double,
  gain : Double,
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  guard compiled.ensure(sample_rate, block_size) is Some(feedback) else {
    return set_browser_init_error("compiled.process", compiled.failure())
  }
  feedback.batch
  ..clear()
  ..set(feedback.constant, freq / BROWSER_TEST_FEEDBACK_FREQ_SCALE)
  .set(feedback.gain, gain)
  if !(feedback.graph.apply(feedback.batch) is Applied) {
    return set_browser_control_error(
      "compiled.process",
      feedback.graph.last_rejection(),
    )
  }
  feedback.graph.process()
  clear_browser_error()
  true
}

///|
#export_name("compiled_output_sample")
pub fn compiled_output_sample(index : Int32) -> Double {
  match compiled.graph() {
    Some(feedback) => checked_sample(index, feedback.graph.output().left())
    None => 0.0
  }
}

///|
fn reset_compiled_graph() -> Unit {
  compiled.reset()
  clear_browser_error()
}

///|
/// Peak magnitude of one block from `[osc(Sine, 440Hz), adsr(0.005, 0.005, 0.5, 0.05),
/// mul(0,1), output(2)]` with gate_on fired. Proves that `Node::mul` in a
/// wasm-gc release build produces non-trivial audio — counter-evidence to the
/// former "Mul wasm-gc bug" memory. Returns -1.0 if compile fails.
#export_name("mul_adsr_peak")
pub fn mul_adsr_peak(sample_rate : Double, block_size : Int32) -> Double {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size~,
  ) catch {
    _ => return -1.0
  }
  let patch = try! @moondsp.Patch::build(b => {
    let osc = b.sine(b.constant(440.0))
    let env = b.adsr(
      gate=b.gate("env"),
      attack=0.005,
      decay=0.005,
      sustain=0.5,
      release=0.05,
    )
    osc * env
  })
  let graph = @moondsp.PatchRuntime(patch, ctx, channels=Mono) catch {
    _ => return -1.0
  }
  guard graph.set_gate("env", true) is Applied else { return -1.0 }
  graph.process()
  let buf = graph.output().left()
  let mut best : Float = 0.0
  for i in 0..<block_size {
    let s = buf[i].abs()
    if s > best {
      best = s
    }
  }
  best.to_double()
}
