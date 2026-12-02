///|
test "compiled dsp rejects implicit stereo to mono output" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("src", PAN_CENTER)),
    ("out", @graph.DspNode::output("pan")),
  ])

  assert_true(
    @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(document), context)
    is None,
  )
}

///|
test "compiled dsp rejects stereo gain, clip, filter and delay" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let stereo_gain = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("src", PAN_CENTER)),
    ("gain", @graph.DspNode::gain("pan", HALF_GAIN)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let stereo_clip = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("src", PAN_CENTER)),
    ("clip", @graph.DspNode::clip("pan", STEREO_CLIP_THRESHOLD)),
    ("out", @graph.DspNode::output("clip")),
  ])
  let stereo_biquad = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("src", PAN_CENTER)),
    (
      "filter",
      @graph.DspNode::biquad(
        input="pan",
        mode=BiquadMode::LowPass,
        cutoff_hz=LOWPASS_CUTOFF,
        q=LOWPASS_Q,
      ),
    ),
    ("out", @graph.DspNode::output("filter")),
  ])
  let stereo_delay = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("src", PAN_CENTER)),
    (
      "delay",
      @graph.DspNode::delay(input="pan", max_delay=MAX_DELAY, delay=DELAY_TIME),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])

  assert_true(
    @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(stereo_gain), context)
    is None,
  )
  assert_true(
    @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(stereo_clip), context)
    is None,
  )
  assert_true(
    @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(stereo_biquad), context)
    is None,
  )
  assert_true(
    @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(stereo_delay), context)
    is None,
  )
}

///|
test "compiled dsp rejects non-finite adsr parameters" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    (
      "env",
      @graph.DspNode::adsr(
        attack=0.0 / 0.0,
        decay=ADSR_DECAY,
        sustain=HALF_GAIN,
        release=0.01,
      ),
    ),
    ("out", @graph.DspNode::output("env")),
  ])

  assert_true(
    @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(document), context)
    is None,
  )
}

///|
test "compiled dsp rejects non-finite constants" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let nan = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(0.0 / 0.0)),
    ("out", @graph.DspNode::output("src")),
  ])
  let inf = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(1.0 / 0.0)),
    ("out", @graph.DspNode::output("src")),
  ])

  assert_true(
    @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(nan), context) is None,
  )
  assert_true(
    @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(inf), context) is None,
  )
}

///|
test "compile_result reports non-finite constant parameter" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(0.0 / 0.0)),
    ("out", @graph.DspNode::output("constant")),
  ])

  match
    @graph.Dsp::compile_result(@graph.AnalyzedGraph::analyze(document), context) {
    Err(@graph.GraphCompileError::InvalidParamValue(name, kind, slot, value)) => {
      @debug.assert_eq(name, "constant")
      @debug.assert_eq(kind, @graph.DspNodeKind::Constant)
      @debug.assert_eq(slot, @graph.GraphParamSlot::Value0)
      assert_true(value.is_nan())
    }
    _ => fail("expected InvalidParamValue for NaN constant")
  }
}

///|
test "compile_result maps optimized errors back to authoring names" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("unused", @graph.DspNode::constant(QUARTER_SAMPLE)),
    ("nan", @graph.DspNode::constant(0.0 / 0.0)),
    ("out", @graph.DspNode::output("nan")),
  ])

  match
    @graph.Dsp::compile_result(@graph.AnalyzedGraph::analyze(document), context) {
    Err(@graph.GraphCompileError::InvalidParamValue(name, kind, slot, value)) => {
      @debug.assert_eq(name, "nan")
      @debug.assert_eq(kind, @graph.DspNodeKind::Constant)
      @debug.assert_eq(slot, @graph.GraphParamSlot::Value0)
      assert_true(value.is_nan())
    }
    _ => fail("expected name-indexed InvalidParamValue")
  }
}

///|
test "compile_result reports missing output" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(QUARTER_SAMPLE)),
  ])

  match
    @graph.Dsp::compile_result(@graph.AnalyzedGraph::analyze(document), context) {
    Err(@graph.GraphCompileError::MissingOutput) => ()
    _ => fail("expected MissingOutput")
  }
}

///|
test "compiled dsp rejects graphs without a final output node" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(QUARTER_SAMPLE)),
  ])

  assert_true(
    @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(document), context)
    is None,
  )
}

///|
test "compiled dsp rejects multiple output nodes" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(QUARTER_SAMPLE)),
    ("out1", @graph.DspNode::output("src")),
    ("out2", @graph.DspNode::output("src")),
  ])

  assert_true(
    @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(document), context)
    is None,
  )
}

///|
test "compiled dsp rejects invalid biquad parameters" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
    (
      "filter",
      @graph.DspNode::biquad(
        input="src",
        mode=BiquadMode::LowPass,
        cutoff_hz=INVALID_NYQUIST_CUTOFF,
        q=LOWPASS_Q,
      ),
    ),
    ("out", @graph.DspNode::output("filter")),
  ])

  assert_true(
    @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(document), context)
    is None,
  )
}

///|
test "compiled dsp topologically sorts declarative filter graph" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=LARGE_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("out", @graph.DspNode::output("filter")),
    (
      "filter",
      @graph.DspNode::biquad(
        input="src",
        mode=BiquadMode::LowPass,
        cutoff_hz=LOWPASS_CUTOFF,
        q=LOWPASS_Q,
      ),
    ),
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(LARGE_BLOCK_SIZE)

  compiled.process(context, output)

  assert_true(output.get(0) > ZERO_SAMPLE)
  assert_true(output.get(0) < UNIT_SAMPLE)
  assert_true(output.get(7) < UNIT_SAMPLE)
}

///|
test "compiled dsp topologically sorts declarative node order" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("out", @graph.DspNode::output("amp")),
    ("amp", @graph.DspNode::gain("osc", HALF_GAIN)),
    ("osc", @graph.DspNode::oscillator(Waveform::Sine, OSCILLATOR_FREQ)),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)

  @debug.assert_eq(output.get(0), ZERO_SAMPLE)
  assert_true(output.any(sample => sample != ZERO_SAMPLE))
  assert_true(
    output.every(sample => sample >= -HALF_GAIN && sample <= HALF_GAIN),
  )
}

///|
test "GraphDocument::of rejects a missing input reference" {
  let mut missing = ""
  try
    ignore(
      @graph.GraphDocument::of([
        ("unused", @graph.DspNode::constant(QUARTER_SAMPLE)),
        ("amp", @graph.DspNode::gain("missing", HALF_GAIN)),
      ]),
    )
  catch {
    @graph.GraphDocumentError::MissingNodeId(name) => missing = name
    _ => ()
  } noraise {
    _ => ()
  }
  @debug.assert_eq(missing, "missing")
}

///|
test "compiled dsp optimizes constant subgraph during compilation" {
  // Build: Constant(3) * Constant(4) -> Output
  // After optimization: Constant(12) -> Output (only 2 nodes to compile)
  let document = @graph.GraphDocument::of([
    ("left", @graph.DspNode::constant(3.0)),
    ("right", @graph.DspNode::constant(4.0)),
    ("product", @graph.DspNode::mul("left", "right")),
    ("out", @graph.DspNode::output("product")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    ctx,
  )
  assert_true(compiled is Some(_))
  // Process and verify output = 12.0 (constant)
  let compiled = compiled.unwrap()
  let buf = AudioBuffer::filled(128)
  compiled.process(ctx, buf)
  @debug.assert_eq(buf.get(0), 12.0)
}

///|
test "compiled dsp compile preserves named authoring controls" {
  let document = @graph.GraphDocument::of([
    ("out", @graph.DspNode::output("osc")),
    ("osc", @graph.DspNode::oscillator(Waveform::Sine, OSCILLATOR_FREQ)),
  ])
  let ctx = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    ctx,
  ).unwrap()

  assert_true(
    compiled.set_param("osc", @graph.GraphParamSlot::Value0, 880.0) is Ok(_),
  )
}

///|
test "compile_result rejects a delay node with zero max delay" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(QUARTER_SAMPLE)),
    ("delay", @graph.DspNode::delay(input="src", max_delay=0.0)),
    ("out", @graph.DspNode::output("delay")),
  ])
  match
    @graph.Dsp::compile_result(@graph.AnalyzedGraph::analyze(document), context) {
    Err(@graph.GraphCompileError::InvalidDelayTime(name, delay, max_delay)) => {
      @debug.assert_eq(name, "delay")
      @debug.assert_eq(delay, 0.0)
      @debug.assert_eq(max_delay, 0.0)
    }
    _ => fail("expected InvalidDelayTime")
  }
}

///|
test "compiled graphs reject delay feedback outside live supported range" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let mono = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
    (
      "delay",
      @graph.DspNode::delay(
        input="src",
        max_delay=MAX_DELAY,
        delay=DELAY_TIME,
        feedback=CLAMPED_HIGH_DELAY_FEEDBACK,
      ),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let stereo = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("src", PAN_CENTER)),
    (
      "delay",
      @graph.DspNode::delay(
        input="pan",
        max_delay=MAX_DELAY,
        delay=DELAY_TIME,
        feedback=CLAMPED_LOW_DELAY_FEEDBACK,
      ),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])

  assert_true(
    @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(mono), context) is None,
  )
  assert_true(
    @graph.StereoDsp::compile(@graph.AnalyzedGraph::analyze(stereo), context)
    is None,
  )
}

///|
test "compiled stereo dsp rejects mono direct to stereo output" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("out", @graph.DspNode::output("src")),
  ])

  assert_true(
    @graph.StereoDsp::compile(@graph.AnalyzedGraph::analyze(document), context)
    is None,
  )
}

///|
test "compiled stereo dsp rejects mono-only processing after pan" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("src", PAN_HARD_LEFT)),
    ("mix", @graph.DspNode::mix("pan", "src")),
    ("out", @graph.DspNode::output("mix")),
  ])

  assert_true(
    @graph.StereoDsp::compile(@graph.AnalyzedGraph::analyze(document), context)
    is None,
  )
}

///|
test "compiled stereo dsp rejects stereo mixdown before stereo output" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("src", PAN_CENTER)),
    ("mono", @graph.DspNode::stereo_mixdown("pan")),
    ("out", @graph.DspNode::output("mono")),
  ])

  assert_true(
    @graph.StereoDsp::compile(@graph.AnalyzedGraph::analyze(document), context)
    is None,
  )
}

///|
test "compiled stereo dsp accepts internal stereo mixdown roundtrip" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan1", @graph.DspNode::pan("src", PAN_CENTER)),
    ("mono", @graph.DspNode::stereo_mixdown("pan1")),
    ("gain", @graph.DspNode::gain("mono", HALF_GAIN)),
    ("pan2", @graph.DspNode::pan("gain", PAN_CENTER)),
    ("out", @graph.DspNode::output("pan2")),
  ])

  assert_true(
    @graph.StereoDsp::compile(@graph.AnalyzedGraph::analyze(document), context)
    is Some(_),
  )
}
