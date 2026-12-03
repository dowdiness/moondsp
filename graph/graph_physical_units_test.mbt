///|
/// The first `count` samples `doc` renders at `rate` Hz, its envelopes gated
/// on before the first block.
fn units_render(
  doc : @graph.GraphDocument,
  rate : Double,
  count : Int32,
) -> Array[Double] raise {
  let ctx = DspContext(sample_rate=SampleRate(rate), block_size=64)
  let dsp = @graph.Dsp::compile(controlled(doc), ctx).unwrap()
  for entry in doc.entries() {
    if entry.1.kind() is Adsr {
      assert_true(dsp.set(Ctl::Gate(entry.0), 1.0) is None)
    }
  }
  let out = AudioBuffer::filled(64)
  let samples = []
  while samples.length() < count {
    dsp.process(ctx, out)
    for i in 0..<64 {
      samples.push(out.get(i))
    }
  }
  samples
}

///|
fn units_first_at_least(samples : Array[Double], level : Double) -> Int32 {
  for i, sample in samples {
    if sample >= level {
      return i
    }
  }
  -1
}

///|
test "an envelope's attack lasts its time in seconds at every sample rate" {
  let doc = @graph.GraphDocument::of([
    ("one", @graph.DspNode::constant(1.0)),
    (
      "env",
      @graph.DspNode::adsr(attack=0.01, decay=0.0, sustain=1.0, release=0.1),
    ),
    (
      "amp",
      @graph.DspNode::envelope_gain(input="one", envelope="env", amount=1.0),
    ),
    ("out", @graph.DspNode::output("amp")),
  ])
  // Halfway through 10 ms of attack: 5 ms in, the 240th sample at 48 kHz
  // and the 480th at 96 kHz.
  let at_48k = units_render(doc, 48000.0, 1024)
  let at_96k = units_render(doc, 96000.0, 2048)
  assert_true((at_48k[239] - 0.5).abs() < 0.000000001)
  assert_true((at_96k[479] - 0.5).abs() < 0.000000001)
}

///|
test "a delay authored in seconds delays by that time at every sample rate" {
  let doc = @graph.GraphDocument::of([
    ("one", @graph.DspNode::constant(1.0)),
    ("late", @graph.DspNode::delay(input="one", max_delay=0.01, delay=0.001)),
    ("out", @graph.DspNode::output("late")),
  ])
  assert_eq(units_first_at_least(units_render(doc, 48000.0, 256), 1.0), 48)
  assert_eq(units_first_at_least(units_render(doc, 96000.0, 256), 1.0), 96)
}

///|
test "a delay time set at run time is in seconds" {
  let doc = @graph.GraphDocument::of([
    ("one", @graph.DspNode::constant(1.0)),
    ("late", @graph.DspNode::delay(input="one", max_delay=0.01, delay=0.001)),
    ("out", @graph.DspNode::output("late")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=64)
  let dsp = @graph.Dsp::compile(controlled(doc), ctx).unwrap()
  assert_true(dsp.set(Ctl::Param("late", DelayTime), 0.002) is None)
  let out = AudioBuffer::filled(64)
  let samples = []
  for _ in 0..<4 {
    dsp.process(ctx, out)
    for i in 0..<64 {
      samples.push(out.get(i))
    }
  }
  assert_eq(units_first_at_least(samples, 1.0), 96)
}
