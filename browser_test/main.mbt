///|
let demo : @ref.Ref[@moondsp.DemoSource] = Ref(@moondsp.DemoSource())

///|
/// Browser test wrapper package that proves mono compiled fallback when
/// stereo initialization fails from the wasm side.
fn main {
  ()
}

///|
const BROWSER_TEST_FEEDBACK_FREQ_SCALE : Double = 440.0

///|
const BROWSER_TEST_FEEDBACK_DEFAULT_CONSTANT : Double = 1.0

///|
const BROWSER_TEST_FEEDBACK_DEFAULT_GAIN : Double = 0.3

///|
const BROWSER_TEST_FEEDBACK_CLIP_THRESHOLD : Double = 1.0

///|
const BROWSER_TEST_FEEDBACK_MAX_GAIN : Double = 0.95

///|
let compiled_graph : @ref.Ref[@moondsp.Dsp[String]?] = Ref(None)

///|
let compiled_context : @ref.Ref[@moondsp.DspContext?] = Ref(None)

///|
/// The one-buffer array the compiled graph renders into, built at init.
let compiled_outputs : @ref.Ref[FixedArray[@moondsp.AudioBuffer]?] = Ref(None)

///|
let compiled_sample_rate : @ref.Ref[Double] = Ref(0.0)

///|
let compiled_block_size : @ref.Ref[Int32] = Ref(0)

///|
pub fn reset_phase() -> Unit {
  demo.val.reset()
  reset_compiled_graph()
}

///|
pub fn tick(freq_hz~ : Double, sample_rate~ : Double) -> Double {
  demo.val.tick_source(source_id=0, freq_hz~, sample_rate~)
}

///|
pub fn tick_source(
  source_id~ : Int32,
  freq_hz~ : Double,
  sample_rate~ : Double,
) -> Double {
  demo.val.tick_source(source_id~, freq_hz~, sample_rate~)
}

///|
pub fn init_compiled_graph(sample_rate : Double, block_size : Int32) -> Bool {
  ensure_compiled_graph(sample_rate, block_size)
}

///|
pub fn process_compiled_block(
  freq : Double,
  gain : Double,
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if !ensure_compiled_graph(sample_rate, block_size) {
    return false
  }
  let graph = compiled_graph.val.unwrap()
  // Set each key on its own: a batch literal would allocate every block.
  if graph.set("constant", bounded_feedback_constant(freq)) is Some(_) ||
    graph.set("gain", bounded_feedback_gain(gain)) is Some(_) {
    return false
  }
  graph.process(compiled_context.val.unwrap(), compiled_outputs.val.unwrap())
  true
}

///|
pub fn compiled_output_sample(index : Int32) -> Double {
  match compiled_outputs.val {
    Some(outputs) => {
      let output = outputs[0]
      if index >= 0 && index < output.length() {
        output.get(index)
      } else {
        0.0
      }
    }
    None => 0.0
  }
}

///|
pub fn init_compiled_stereo_graph(
  _sample_rate : Double,
  _block_size : Int32,
) -> Bool {
  false
}

///|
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
pub fn compiled_stereo_left_sample(_index : Int32) -> Double {
  0.0
}

///|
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
  let outputs : FixedArray[@moondsp.AudioBuffer] = [
    @moondsp.AudioBuffer::filled(block_size),
  ]
  let document = try! @moondsp.GraphDocument::of([
    (
      "constant",
      @moondsp.DspNode::constant(BROWSER_TEST_FEEDBACK_DEFAULT_CONSTANT),
    ),
    ("mix", @moondsp.DspNode::mix("constant", "clip")),
    ("gain", @moondsp.DspNode::gain("mix", BROWSER_TEST_FEEDBACK_DEFAULT_GAIN)),
    (
      "clip",
      @moondsp.DspNode::clip("gain", BROWSER_TEST_FEEDBACK_CLIP_THRESHOLD),
    ),
    ("out", @moondsp.DspNode::output("clip")),
  ])
  let graph = @moondsp.Dsp::compile(
    @moondsp.BoundTemplate::of(@moondsp.AnalyzedGraph::analyze(document), [
      @moondsp.ControlBinding::graph(
        key="constant",
        node="constant",
        param=Value,
      ),
      @moondsp.ControlBinding::graph(key="gain", node="gain", param=Amount),
    ]),
    context,
    channels=Mono,
  ) catch {
    _ => {
      reset_compiled_graph()
      return false
    }
  }
  compiled_graph.val = Some(graph)
  compiled_context.val = Some(context)
  compiled_outputs.val = Some(outputs)
  compiled_sample_rate.val = sample_rate
  compiled_block_size.val = block_size
  true
}

///|
fn bounded_feedback_constant(freq : Double) -> Double {
  if freq.is_nan() || freq.is_inf() {
    BROWSER_TEST_FEEDBACK_DEFAULT_CONSTANT
  } else {
    let normalized = freq / BROWSER_TEST_FEEDBACK_FREQ_SCALE
    if normalized < 0.0 {
      0.0
    } else if normalized > 1.0 {
      1.0
    } else {
      normalized
    }
  }
}

///|
fn bounded_feedback_gain(gain : Double) -> Double {
  if gain.is_nan() || gain.is_inf() {
    BROWSER_TEST_FEEDBACK_DEFAULT_GAIN
  } else if gain < 0.0 {
    0.0
  } else if gain > BROWSER_TEST_FEEDBACK_MAX_GAIN {
    BROWSER_TEST_FEEDBACK_MAX_GAIN
  } else {
    gain
  }
}

///|
fn reset_compiled_graph() -> Unit {
  compiled_graph.val = None
  compiled_context.val = None
  compiled_outputs.val = None
  compiled_sample_rate.val = 0.0
  compiled_block_size.val = 0
}

///|
/// Peak magnitude of one block from `[osc(Sine, 440Hz), adsr(0.005, 0.005, 0.5, 0.05),
/// mul(0,1), output(2)]` with gate_on fired. Proves that `DspNode::mul` in a
/// wasm-gc release build produces non-trivial audio — counter-evidence to the
/// former "Mul wasm-gc bug" memory. Returns -1.0 if compile fails.
pub fn mul_adsr_peak(sample_rate : Double, block_size : Int32) -> Double {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(sample_rate),
    block_size~,
  ) catch {
    _ => return -1.0
  }
  let document = try! @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
    (
      "env",
      @moondsp.DspNode::adsr(
        attack=0.005,
        decay=0.005,
        sustain=0.5,
        release=0.05,
      ),
    ),
    ("voice", @moondsp.DspNode::mul("osc", "env")),
    ("out", @moondsp.DspNode::output("voice")),
  ])
  let graph = @moondsp.Dsp::compile(
    @moondsp.BoundTemplate::of(@moondsp.AnalyzedGraph::analyze(document), [
      @moondsp.ControlBinding::gate(key="env", node="env"),
    ]),
    ctx,
    channels=Mono,
  ) catch {
    _ => return -1.0
  }
  ignore(graph.set("env", 1.0))
  let outputs : FixedArray[@moondsp.AudioBuffer] = [
    @moondsp.AudioBuffer::filled(block_size),
  ]
  graph.process(ctx, outputs)
  let buf = outputs[0]
  for i in 0..<block_size; best = 0.0 {
    let s = buf.get(i).abs()
    if s > best {
      continue s
    }
    continue best
  } nobreak {
    best
  }
}
