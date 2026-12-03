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
fn document(nodes : Array[(String, @graph.DspNode)]) -> @graph.GraphDocument {
  @graph.GraphDocument::of(nodes) catch {
    _ => abort("document")
  }
}

///|
fn unbound(
  nodes : Array[(String, @graph.DspNode)],
) -> @graph.BoundTemplate[Unit] {
  @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(document(nodes)),
    ([] : Array[@graph.ControlBinding[Unit]]),
  ) catch {
    _ => abort("bind")
  }
}

///|
fn mono(
  nodes : Array[(String, @graph.DspNode)],
  context : @dsp.DspContext,
) -> @graph.Dsp[Unit] {
  @graph.Dsp::compile(unbound(nodes), context) catch {
    _ => abort("compile")
  }
}

///|
fn stereo(
  nodes : Array[(String, @graph.DspNode)],
  context : @dsp.DspContext,
) -> @graph.StereoDsp[Unit] {
  @graph.StereoDsp::compile(unbound(nodes), context) catch {
    _ => abort("compile stereo")
  }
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
      ("saw", @graph.DspNode::oscillator(@dsp.Waveform::Saw, 110.0)),
      ("noise", @graph.DspNode::noise(7U)),
      ("source", @graph.DspNode::mix("saw", "noise")),
      (
        "env",
        @graph.DspNode::adsr(
          attack=0.005,
          decay=0.05,
          sustain=0.5,
          release=0.05,
        ),
      ),
      ("shaped", @graph.DspNode::mul("source", "env")),
      (
        "echo",
        @graph.DspNode::delay(
          input="shaped",
          max_delay=0.01,
          delay=0.005,
          feedback=0.3,
        ),
      ),
      ("amp", @graph.DspNode::gain("echo", 0.8)),
      ("limit", @graph.DspNode::clip("amp", 0.9)),
      ("pitch", @graph.DspNode::constant(330.0)),
      ("tri", @graph.DspNode::oscillator_from("pitch", @dsp.Waveform::Triangle)),
      (
        "voiced",
        @graph.DspNode::envelope_gain(input="tri", envelope="env", amount=0.5),
      ),
      (
        "sample",
        @graph.DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
      ),
      ("both", @graph.DspNode::mix("limit", "voiced")),
      ("all", @graph.DspNode::mix("both", "sample")),
      (
        "filter",
        @graph.DspNode::biquad(
          input="all",
          mode=LowPass,
          cutoff_hz=1200.0,
          q=0.7,
        ),
      ),
      ("out", @graph.DspNode::output("filter")),
    ],
    context,
  )
  let stereo_dsp = stereo(
    [
      ("square", @graph.DspNode::oscillator(@dsp.Waveform::Square, 220.0)),
      ("pan", @graph.DspNode::pan("square", -0.4)),
      ("amp", @graph.DspNode::gain("pan", 0.7)),
      (
        "filter",
        @graph.DspNode::biquad(
          input="amp",
          mode=HighPass,
          cutoff_hz=300.0,
          q=0.9,
        ),
      ),
      (
        "echo",
        @graph.DspNode::delay(
          input="filter",
          max_delay=0.01,
          delay=100.0 / 48000.0,
          feedback=0.2,
        ),
      ),
      ("limit", @graph.DspNode::clip("echo", 0.8)),
      ("out", @graph.DspNode::output("limit")),
    ],
    context,
  )
  let mixdown_dsp = mono(
    [
      ("sine", @graph.DspNode::oscillator(@dsp.Waveform::Sine, 440.0)),
      ("pan", @graph.DspNode::pan("sine", 0.2)),
      ("mixdown", @graph.DspNode::stereo_mixdown("pan")),
      ("out", @graph.DspNode::output("mixdown")),
    ],
    context,
  )
  mono_dsp.gate_envelopes(true)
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
      ("carrier", @graph.DspNode::oscillator(@dsp.Waveform::Sine, 220.0)),
      ("pitch", @graph.DspNode::mix("carrier", "amp")),
      ("fm", @graph.DspNode::oscillator_from("pitch", @dsp.Waveform::Sine)),
      ("amp", @graph.DspNode::gain("fm", 0.5)),
      ("out", @graph.DspNode::output("amp")),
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
    ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Sine, 220.0)),
    ("out", @graph.DspNode::output("osc")),
  ]
  let saw = [
    ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Saw, 330.0)),
    ("out", @graph.DspNode::output("osc")),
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

///|
/// A sine through a gain: key 0 sets the gain, key 1 the frequency.
fn keyed(context : @dsp.DspContext) -> @graph.Dsp[Int32] {
  let template = @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(
      document([
        ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Sine, 220.0)),
        ("amp", @graph.DspNode::gain("osc", 0.5)),
        ("out", @graph.DspNode::output("amp")),
      ]),
    ),
    [
      @graph.ControlBinding::graph(key=0, node="amp", param=Amount),
      @graph.ControlBinding::graph(key=1, node="osc", param=Frequency),
    ],
  ) catch {
    _ => abort("bind keyed")
  }
  @graph.Dsp::compile(template, context) catch {
    _ => abort("compile keyed")
  }
}

///|
/// The slot of `key` in `dsp`.
fn slot(dsp : @graph.Dsp[Int32], key : Int32) -> @graph.ControlSlot {
  guard dsp.slot(key) is Some(slot) else { abort("slot") }
  slot
}

///|
pub fn keyed_set(blocks : Int32) -> Double {
  let context = context()
  let dsp = keyed(context)
  let gain = slot(dsp, 0)
  let out = @dsp.AudioBuffer::filled(128)
  let mut sum = 0.0
  for i in 0..<blocks {
    guard dsp.write(gain, 0.25 + (i % 4).to_double() * 0.125) is None else {
      abort("write")
    }
    dsp.process(context, out)
    sum = sum + out.get(17)
  }
  sum
}

///|
pub fn keyed_set_all(blocks : Int32) -> Double {
  let context = context()
  let dsp = keyed(context)
  let batch = @graph.ControlBatch(2)
  batch.push(slot(dsp, 0), 0.75)
  batch.push(slot(dsp, 1), 330.0)
  let out = @dsp.AudioBuffer::filled(128)
  let mut sum = 0.0
  for _ in 0..<blocks {
    guard dsp.set_all(batch) is None else { abort("set_all") }
    dsp.process(context, out)
    sum = sum + out.get(17)
  }
  sum
}

///|
/// A batch of two slots staged again every block with changing values.
pub fn keyed_batch_changing(blocks : Int32) -> Double {
  let context = context()
  let dsp = keyed(context)
  let gain = slot(dsp, 0)
  let frequency = slot(dsp, 1)
  let batch = @graph.ControlBatch(2)
  let out = @dsp.AudioBuffer::filled(128)
  let mut sum = 0.0
  for i in 0..<blocks {
    batch.clear()
    batch.push(gain, 0.25 + (i % 4).to_double() * 0.125)
    batch.push(frequency, 220.0 + (i % 7).to_double() * 10.0)
    guard dsp.set_all(batch) is None else { abort("set_all") }
    dsp.process(context, out)
    sum = sum + out.get(17)
  }
  sum
}
