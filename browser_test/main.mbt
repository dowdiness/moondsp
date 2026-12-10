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
  guard !freq_hz.is_nan() && !freq_hz.is_inf() else { return 0.0 }
  self.oscillator.tick_waveform(
    waveform~,
    step=@moondsp.PhaseStep::from_valid(freq_hz, self.sample_rate),
  )
}

///|
let demo : @ref.Ref[DemoSource?] = Ref(None)

///|
/// Browser test wrapper package that proves mono compiled fallback when
/// stereo initialization fails from the wasm side.

///|
const BROWSER_TEST_FEEDBACK_FREQ_SCALE : Double = 440.0

///|
const BROWSER_TEST_FEEDBACK_DEFAULT_CONSTANT : Double = 1.0

///|
const BROWSER_TEST_FEEDBACK_DEFAULT_GAIN : Double = 0.3

///|
const BROWSER_TEST_FEEDBACK_CLIP_THRESHOLD : Double = 1.0

///|
/// The feedback graph and the batch each block stages, its slots resolved
/// once.
priv struct CompiledFeedback {
  graph : @moondsp.AudioPatch[String]
  batch : @moondsp.ControlUpdate[String]
  constant : @moondsp.ControlSlot
  gain : @moondsp.ControlSlot
}

///|
let compiled_graph : @ref.Ref[CompiledFeedback?] = Ref(None)

///|
let compiled_context : @ref.Ref[@moondsp.DspContext?] = Ref(None)

///|
let compiled_sample_rate : @ref.Ref[Double] = Ref(0.0)

///|
let compiled_block_size : @ref.Ref[Int32] = Ref(0)

///|
#export_name("init_demo")
pub fn init_demo(sample_rate : Double) -> Bool {
  let rate = @moondsp.SampleRate(sample_rate) catch {
    _ => {
      demo.val = None
      return false
    }
  }
  demo.val = Some(DemoSource(rate))
  true
}

///|
#export_name("reset_phase")
pub fn reset_phase() -> Unit {
  match demo.val {
    Some(source) => source.reset()
    None => ()
  }
  reset_compiled_graph()
}

///|
#export_name("tick")
pub fn tick(freq_hz~ : Double) -> Double {
  match demo.val {
    Some(source) => source.tick_source(source_id=0, freq_hz~).to_double()
    None => 0.0
  }
}

///|
#export_name("tick_source")
pub fn tick_source(source_id~ : Int32, freq_hz~ : Double) -> Double {
  match demo.val {
    Some(source) => source.tick_source(source_id~, freq_hz~).to_double()
    None => 0.0
  }
}

///|
#export_name("init_compiled_graph")
pub fn init_compiled_graph(sample_rate : Double, block_size : Int32) -> Bool {
  ensure_compiled_graph(sample_rate, block_size)
}

///|
#export_name("process_compiled_block")
pub fn process_compiled_block(
  freq : Double,
  gain : Double,
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if !ensure_compiled_graph(sample_rate, block_size) {
    return false
  }
  let feedback = compiled_graph.val.unwrap()
  feedback.batch.clear()
  feedback.batch.set(feedback.constant, freq / BROWSER_TEST_FEEDBACK_FREQ_SCALE)
  feedback.batch.set(feedback.gain, gain)
  if !(feedback.graph.apply(feedback.batch) is Applied) {
    return false
  }
  feedback.graph.process(compiled_context.val.unwrap())
  true
}

///|
#export_name("compiled_output_sample")
pub fn compiled_output_sample(index : Int32) -> Double {
  match compiled_graph.val {
    Some(feedback) => {
      let output = feedback.graph.left()
      if index >= 0 && index < output.length() {
        output.get(index).to_double()
      } else {
        0.0
      }
    }
    None => 0.0
  }
}

///|
#export_name("init_compiled_stereo_graph")
pub fn init_compiled_stereo_graph(
  _sample_rate : Double,
  _block_size : Int32,
) -> Bool {
  false
}

///|
#export_name("process_compiled_stereo_block")
pub fn process_compiled_stereo_block(
  _freq : Double,
  _gain : Double,
  _pan : Double,
  _delay_samples : Double,
  _cutoff : Double,
  _sample_rate : Double,
  _block_size : Int32,
) -> Bool {
  false
}

///|
#export_name("compiled_stereo_left_sample")
pub fn compiled_stereo_left_sample(_index : Int32) -> Double {
  0.0
}

///|
#export_name("compiled_stereo_right_sample")
pub fn compiled_stereo_right_sample(_index : Int32) -> Double {
  0.0
}

///|
fn ensure_compiled_graph(sample_rate : Double, block_size : Int32) -> Bool {
  if block_size <= 0 {
    reset_compiled_graph()
    return false
  }
  if compiled_graph.val is Some(_) &&
    compiled_sample_rate.val == sample_rate &&
    compiled_block_size.val == block_size {
    return true
  }

  let context = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size~,
  ) catch {
    _ => {
      reset_compiled_graph()
      return false
    }
  }
  let document = try! @moondsp.Patch([
    (
      "constant",
      @moondsp.Node::constant(BROWSER_TEST_FEEDBACK_DEFAULT_CONSTANT),
    ),
    ("mix", @moondsp.Node::mix("constant", "clip")),
    ("gain", @moondsp.Node::gain("mix", BROWSER_TEST_FEEDBACK_DEFAULT_GAIN)),
    ("clip", @moondsp.Node::clip("gain", BROWSER_TEST_FEEDBACK_CLIP_THRESHOLD)),
    ("out", @moondsp.Node::output("clip")),
  ])
  let graph = @moondsp.AudioPatch(
    document.with_controls([
      @moondsp.Binding::param(key="constant", node="constant", param=Value),
      @moondsp.Binding::param(key="gain", node="gain", param=Gain),
    ]),
    context,
    channels=Mono,
  ) catch {
    _ => {
      reset_compiled_graph()
      return false
    }
  }
  compiled_graph.val = Some({
    graph,
    batch: try! @moondsp.ControlUpdate(2),
    constant: graph.slot("constant").unwrap(),
    gain: graph.slot("gain").unwrap(),
  })
  compiled_context.val = Some(context)
  compiled_sample_rate.val = sample_rate
  compiled_block_size.val = block_size
  true
}

///|
fn reset_compiled_graph() -> Unit {
  compiled_graph.val = None
  compiled_context.val = None
  compiled_sample_rate.val = 0.0
  compiled_block_size.val = 0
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
  let document = try! @moondsp.Patch([
    ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 440.0)),
    (
      "env",
      @moondsp.Node::adsr(attack=0.005, decay=0.005, sustain=0.5, release=0.05),
    ),
    ("voice", @moondsp.Node::mul("osc", "env")),
    ("out", @moondsp.Node::output("voice")),
  ])
  let graph = @moondsp.AudioPatch(
    document.with_controls([@moondsp.Binding::gate(key="env", node="env")]),
    ctx,
    channels=Mono,
  ) catch {
    _ => return -1.0
  }
  ignore(graph.set("env", 1.0))
  graph.process(ctx)
  let buf = graph.left()
  for i in 0..<block_size; best = (0.0 : Float) {
    let s = buf.get(i).abs()
    if s > best {
      continue s
    }
    continue best
  } nobreak {
    best.to_double()
  }
}
