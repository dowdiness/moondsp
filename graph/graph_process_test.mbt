///|
test "compiled dsp renders a constant graph" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(QUARTER_SAMPLE)),
    ("out", @graph.DspNode::output("src")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)

  @debug.assert_eq(output.get(0), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(1), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(2), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(3), QUARTER_SAMPLE)
}

///|
test "compiled dsp renders an oscillator gain clip chain" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=LARGE_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("osc", @graph.DspNode::oscillator(Waveform::Sine, OSCILLATOR_FREQ)),
    ("amp", @graph.DspNode::gain("osc", HALF_GAIN)),
    ("clip", @graph.DspNode::clip("amp", CLIP_THRESHOLD)),
    ("out", @graph.DspNode::output("clip")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(LARGE_BLOCK_SIZE)

  compiled.process(context, output)

  @debug.assert_eq(output.get(0), ZERO_SAMPLE)
  assert_true(output.any(sample => sample != ZERO_SAMPLE))
  assert_true(
    output.every(sample => sample >= -CLIP_THRESHOLD && sample <= CLIP_THRESHOLD),
  )
}

///|
test "compiled dsp mixes two constants" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("a", @graph.DspNode::constant(QUARTER_SAMPLE)),
    ("b", @graph.DspNode::constant(NEGATIVE_MIX_SAMPLE)),
    ("mix", @graph.DspNode::mix("a", "b")),
    ("out", @graph.DspNode::output("mix")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)

  @debug.assert_eq(output.get(0), MIXED_SAMPLE)
  @debug.assert_eq(output.get(1), MIXED_SAMPLE)
  @debug.assert_eq(output.get(2), MIXED_SAMPLE)
  @debug.assert_eq(output.get(3), MIXED_SAMPLE)
}

///|
test "compiled dsp noise graph stays bounded and non-zero" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=LARGE_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("noise", @graph.DspNode::noise(NOISE_SEED)),
    ("out", @graph.DspNode::output("noise")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(LARGE_BLOCK_SIZE)

  compiled.process(context, output)

  assert_true(output.any(sample => sample != ZERO_SAMPLE))
  assert_true(
    output.every(sample => sample >= -UNIT_SAMPLE && sample <= UNIT_SAMPLE),
  )
}

///|
test "compiled dsp applies adsr envelope through multiply" {
  let context = DspContext(
    sample_rate=SampleRate(ADSR_TEST_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("out", @graph.DspNode::output("voice")),
    ("voice", @graph.DspNode::mul("env", "constant")),
    (
      "env",
      @graph.DspNode::adsr(
        attack_ms=ADSR_ATTACK_MS,
        decay_ms=ADSR_DECAY_MS,
        sustain=ADSR_SUSTAIN_LEVEL,
        release_ms=ADSR_RELEASE_MS,
      ),
    ),
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.apply_control(@graph.GraphControl::gate_on("env")) is Ok(_),
  )
  compiled.process(context, output)

  @debug.assert_eq(output.get(0), UNIT_SAMPLE)
  @debug.assert_eq(output.get(1), ADSR_SUSTAIN_LEVEL)
  @debug.assert_eq(output.get(2), ADSR_SUSTAIN_LEVEL)
  @debug.assert_eq(output.get(3), ADSR_SUSTAIN_LEVEL)

  assert_true(
    compiled.apply_control(@graph.GraphControl::gate_off("env")) is Ok(_),
  )
  compiled.process(context, output)

  @debug.assert_eq(output.get(0), 0.125)
  @debug.assert_eq(output.get(1), ZERO_SAMPLE)
  @debug.assert_eq(output.get(2), ZERO_SAMPLE)
  @debug.assert_eq(output.get(3), ZERO_SAMPLE)
}

///|
test "compiled dsp applies low-pass biquad in graph" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=LARGE_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
    (
      "filter",
      @graph.DspNode::biquad(
        input="src",
        mode=BiquadMode::LowPass,
        cutoff_hz=LOWPASS_CUTOFF,
        q=LOWPASS_Q,
      ),
    ),
    ("out", @graph.DspNode::output("filter")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(LARGE_BLOCK_SIZE)

  compiled.process(context, output)

  assert_true(output.get(0) > ZERO_SAMPLE)
  assert_true(output.get(0) < UNIT_SAMPLE)
  assert_true(output.get(1) > output.get(0))
  assert_true(output.get(2) > output.get(1))
  assert_true(output.get(7) < UNIT_SAMPLE)
}

///|
test "compiled dsp applies delay line in graph across blocks" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
    (
      "delay",
      @graph.DspNode::delay(
        input="src",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=DELAY_SAMPLES,
      ),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)

  @debug.assert_eq(output.get(0), ZERO_SAMPLE)
  @debug.assert_eq(output.get(1), ZERO_SAMPLE)
  @debug.assert_eq(output.get(2), UNIT_SAMPLE)
  @debug.assert_eq(output.get(3), UNIT_SAMPLE)

  compiled.process(context, output)

  @debug.assert_eq(output.get(0), UNIT_SAMPLE)
  @debug.assert_eq(output.get(1), UNIT_SAMPLE)
  @debug.assert_eq(output.get(2), UNIT_SAMPLE)
  @debug.assert_eq(output.get(3), UNIT_SAMPLE)
}

///|
test "compiled dsp silences when runtime block exceeds compiled capacity" {
  let compile_context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let runtime_context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=LARGE_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(QUARTER_SAMPLE)),
    ("out", @graph.DspNode::output("src")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    compile_context,
  ).unwrap()
  let output = AudioBuffer::filled(LARGE_BLOCK_SIZE, init=UNIT_SAMPLE)

  compiled.process(runtime_context, output)

  assert_true(output.every(sample => sample == ZERO_SAMPLE))
}

///|
test "compiled dsp: oscillator reads frequency from input buffer" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("freq", @graph.DspNode::constant(OSCILLATOR_FREQ)),
    ("osc", @graph.DspNode::oscillator_from("freq", Waveform::Sine)),
    ("out", @graph.DspNode::output("osc")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)

  @debug.assert_eq(output.get(0), ZERO_SAMPLE)
  assert_true(output.any(sample => sample != ZERO_SAMPLE))
}

///|
test "compiled dsp: FM oscillator with modulated frequency" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=LARGE_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("osc", @graph.DspNode::oscillator(Waveform::Sine, 2.0)),
    ("constant", @graph.DspNode::constant(300.0)),
    ("mod", @graph.DspNode::gain("osc", 100.0)),
    ("freq", @graph.DspNode::mix("mod", "constant")),
    ("carrier", @graph.DspNode::oscillator_from("freq", Waveform::Sine)),
    ("out", @graph.DspNode::output("carrier")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(LARGE_BLOCK_SIZE)

  compiled.process(context, output)

  assert_true(output.any(sample => sample != ZERO_SAMPLE))
}

///|
test "process: clean graph has zero sanitized count" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("osc", @graph.DspNode::oscillator(Waveform::Sine, OSCILLATOR_FREQ)),
    ("out", @graph.DspNode::output("osc")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  compiled.process(context, output)
  @debug.assert_eq(compiled.last_sanitized_count(), 0)
}

///|
test "process: NaN constant is rejected at compile time" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(@double.not_a_number)),
    ("out", @graph.DspNode::output("src")),
  ])
  // NaN constants are caught by validation — compile returns None
  assert_true(
    @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(document), context)
    is None,
  )
}

///|
test "process: last_sanitized_count resets each call" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(1.0)),
    ("out", @graph.DspNode::output("src")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  compiled.process(context, output)
  @debug.assert_eq(compiled.last_sanitized_count(), 0)
  // Second call also returns 0
  compiled.process(context, output)
  @debug.assert_eq(compiled.last_sanitized_count(), 0)
}
