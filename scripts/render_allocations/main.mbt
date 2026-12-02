///|
fn main {

}

///|
fn context(samples? : @dsp.SampleStore) -> @dsp.DspContext {
  @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
    samples?,
  ) catch {
    _ => abort("context")
  }
}

///|
fn mono(nodes : Array[@graph.DspNode], context : @dsp.DspContext) -> @graph.Dsp {
  guard @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(nodes), context)
    is Some(dsp) else {
    abort("compile")
  }
  dsp
}

///|
fn stereo(
  nodes : Array[@graph.DspNode],
  context : @dsp.DspContext,
) -> @graph.StereoDsp {
  guard @graph.StereoDsp::compile(@graph.AnalyzedGraph::analyze(nodes), context)
    is Some(dsp) else {
    abort("compile stereo")
  }
  dsp
}

///|
pub fn render_every_node_kind(blocks : Int32) -> Double {
  let store = @dsp.SampleStore(entries=1, max_length=4096, capacity=4096)
  let waveform = FixedArray::makei(4096, i => {
    Float::from_double((i % 64).to_double() / 64.0)
  })
  guard store.register(0, waveform, root_pitch=60.0) is None else {
    abort("register")
  }
  let context = context(samples=store)
  let mono_dsp = mono(
    [
      @graph.DspNode::oscillator(@dsp.Waveform::Saw, 110.0),
      @graph.DspNode::noise(7U),
      @graph.DspNode::mix(0, 1),
      @graph.DspNode::adsr(
        attack_ms=5.0,
        decay_ms=50.0,
        sustain=0.5,
        release_ms=50.0,
      ),
      @graph.DspNode::mul(2, 3),
      @graph.DspNode::delay(
        input=4,
        max_delay_samples=480,
        delay_samples=240,
        feedback=0.3,
      ),
      @graph.DspNode::gain(5, 0.8),
      @graph.DspNode::clip(6, 0.9),
      @graph.DspNode::constant(330.0),
      @graph.DspNode::oscillator_from(8, @dsp.Waveform::Triangle),
      @graph.DspNode::envelope_gain(input=9, envelope=3, amount=0.5),
      @graph.DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
      @graph.DspNode::mix(7, 10),
      @graph.DspNode::mix(12, 11),
      @graph.DspNode::biquad(input=13, mode=LowPass, cutoff_hz=1200.0, q=0.7),
      @graph.DspNode::output(14),
    ],
    context,
  )
  let stereo_dsp = stereo(
    [
      @graph.DspNode::oscillator(@dsp.Waveform::Square, 220.0),
      @graph.DspNode::pan(0, -0.4),
      @graph.DspNode::stereo_gain(input=1, amount=0.7),
      @graph.DspNode::stereo_biquad(
        input=2,
        mode=HighPass,
        cutoff_hz=300.0,
        q=0.9,
      ),
      @graph.DspNode::stereo_delay(
        input=3,
        max_delay_samples=480,
        delay_samples=100,
        feedback=0.2,
      ),
      @graph.DspNode::stereo_clip(input=4, threshold=0.8),
      @graph.DspNode::stereo_output(5),
    ],
    context,
  )
  let mixdown_dsp = mono(
    [
      @graph.DspNode::oscillator(@dsp.Waveform::Sine, 440.0),
      @graph.DspNode::pan(0, 0.2),
      @graph.DspNode::stereo_mixdown(1),
      @graph.DspNode::output(2),
    ],
    context,
  )
  ignore(mono_dsp.gate_on(3))
  let out = @dsp.AudioBuffer::filled(128)
  let left = @dsp.AudioBuffer::filled(128)
  let right = @dsp.AudioBuffer::filled(128)
  let mut sum = 0.0
  for _ in 0..<blocks {
    mono_dsp.process(context, out)
    sum = sum + out.get(5)
    stereo_dsp.process(context, left, right)
    sum = sum + left.get(9) + right.get(99)
    mixdown_dsp.process(context, out)
    sum = sum + out.get(77)
  }
  sum
}

///|
pub fn render_feedback(blocks : Int32) -> Double {
  let context = context()
  let dsp = mono(
    [
      @graph.DspNode::oscillator(@dsp.Waveform::Sine, 220.0),
      @graph.DspNode::mix(0, 3),
      @graph.DspNode::oscillator_from(1, @dsp.Waveform::Sine),
      @graph.DspNode::gain(2, 0.5),
      @graph.DspNode::output(3),
    ],
    context,
  )
  guard dsp.has_feedback_edges() else { abort("no feedback edge") }
  let out = @dsp.AudioBuffer::filled(128)
  let mut sum = 0.0
  for _ in 0..<blocks {
    dsp.process(context, out)
    sum = sum + out.get(31)
  }
  sum
}

///|
pub fn render_hot_swap(blocks : Int32) -> Double {
  let context = context()
  let sine = [
    @graph.DspNode::oscillator(@dsp.Waveform::Sine, 220.0),
    @graph.DspNode::output(0),
  ]
  let saw = [
    @graph.DspNode::oscillator(@dsp.Waveform::Saw, 330.0),
    @graph.DspNode::output(0),
  ]
  let swap = @graph.DspHotSwap::from_graph(
    mono(sine, context),
    crossfade_samples=blocks * 128,
  )
  guard swap.queue_swap(mono(saw, context)) is Ok(_) else { abort("swap") }
  let out = @dsp.AudioBuffer::filled(128)
  let mut sum = 0.0
  for _ in 0..<blocks {
    swap.process(context, out)
    sum = sum + out.get(64)
  }
  sum
}

///|
pub fn tick_demo(calls : Int32) -> Double {
  let source = @dsp.DemoSource()
  let mut sum = 0.0
  for i in 0..<calls {
    sum = sum +
      source.tick_source(
        source_id=i % 5,
        freq_hz=220.0 + (i % 7).to_double(),
        sample_rate=48000.0,
      )
  }
  sum +
  source.tick_source(source_id=0, freq_hz=0.0 / 0.0, sample_rate=48000.0) +
  source.tick_source(source_id=4, freq_hz=440.0, sample_rate=0.0)
}
