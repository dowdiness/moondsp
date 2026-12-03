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
    try @graph.Dsp::compile(controlled(document), context) catch {
      _ => true
    } noraise {
      _ => false
    },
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
    try @graph.Dsp::compile(controlled(stereo_gain), context) catch {
      _ => true
    } noraise {
      _ => false
    },
  )
  assert_true(
    try @graph.Dsp::compile(controlled(stereo_clip), context) catch {
      _ => true
    } noraise {
      _ => false
    },
  )
  assert_true(
    try @graph.Dsp::compile(controlled(stereo_biquad), context) catch {
      _ => true
    } noraise {
      _ => false
    },
  )
  assert_true(
    try @graph.Dsp::compile(controlled(stereo_delay), context) catch {
      _ => true
    } noraise {
      _ => false
    },
  )
}

///|
test "GraphDocument::of rejects non-finite adsr parameters" {
  let error = document_error([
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
  assert_true(error is Some(InvalidParamValue("env", Attack, _)))
}

///|
test "GraphDocument::of rejects non-finite constants" {
  for value in [0.0 / 0.0, 1.0 / 0.0] {
    let error = document_error([
      ("src", @graph.DspNode::constant(value)),
      ("out", @graph.DspNode::output("src")),
    ])
    assert_true(error is Some(InvalidParamValue("src", Value, _)))
  }
}

///|
test "compile maps optimized errors back to authoring names" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("unused", @graph.DspNode::constant(QUARTER_SAMPLE)),
    ("src", @graph.DspNode::constant(QUARTER_SAMPLE)),
    (
      "filter",
      @graph.DspNode::biquad(
        input="src",
        mode=LowPass,
        cutoff_hz=30000.0,
        q=0.707,
      ),
    ),
    ("out", @graph.DspNode::output("filter")),
  ])

  let template = controlled(document)
  try @graph.Dsp::compile(template, context) catch {
    InvalidParamValue(name, kind, param, value) => {
      @debug.assert_eq(name, "filter")
      @debug.assert_eq(kind, @graph.DspNodeKind::Biquad)
      @debug.assert_eq(param, @graph.GraphParam::Cutoff)
      @debug.assert_eq(value, 30000.0)
    }
    _ => fail("expected name-indexed InvalidParamValue")
  } noraise {
    _ => fail("expected name-indexed InvalidParamValue")
  }
}

///|
test "compile reports missing output" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(QUARTER_SAMPLE)),
  ])

  let template = controlled(document)
  try @graph.Dsp::compile(template, context) catch {
    MissingOutput => ()
    _ => fail("expected MissingOutput")
  } noraise {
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
    try @graph.Dsp::compile(controlled(document), context) catch {
      _ => true
    } noraise {
      _ => false
    },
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
    try @graph.Dsp::compile(controlled(document), context) catch {
      _ => true
    } noraise {
      _ => false
    },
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
    try @graph.Dsp::compile(controlled(document), context) catch {
      _ => true
    } noraise {
      _ => false
    },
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
  let compiled = @graph.Dsp::compile(controlled(document), context)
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
  let compiled = @graph.Dsp::compile(controlled(document), context)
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
  let compiled = @graph.Dsp::compile(controlled(document), ctx)
  // Process and verify output = 12.0 (constant)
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
  let compiled = @graph.Dsp::compile(controlled(document), ctx)

  assert_true(
    compiled.set(Ctl::Param("osc", @graph.GraphParam::Frequency), 880.0) is None,
  )
}

///|
test "GraphDocument::of rejects a delay node with zero max delay" {
  let error = document_error([
    ("src", @graph.DspNode::constant(QUARTER_SAMPLE)),
    ("delay", @graph.DspNode::delay(input="src", max_delay=0.0)),
    ("out", @graph.DspNode::output("delay")),
  ])
  assert_true(error is Some(InvalidParamValue("delay", DelayTime, 0.0)))
}

///|
test "GraphDocument::of rejects delay feedback outside the supported range" {
  for feedback in [CLAMPED_HIGH_DELAY_FEEDBACK, CLAMPED_LOW_DELAY_FEEDBACK] {
    let error = document_error([
      ("src", @graph.DspNode::constant(UNIT_SAMPLE)),
      (
        "delay",
        @graph.DspNode::delay(
          input="src",
          max_delay=MAX_DELAY,
          delay=DELAY_TIME,
          feedback~,
        ),
      ),
      ("out", @graph.DspNode::output("delay")),
    ])
    assert_true(
      error is Some(InvalidParamValue("delay", Feedback, value)) &&
      value == feedback,
    )
  }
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
    try @graph.StereoDsp::compile(controlled(document), context) catch {
      _ => true
    } noraise {
      _ => false
    },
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
    try @graph.StereoDsp::compile(controlled(document), context) catch {
      _ => true
    } noraise {
      _ => false
    },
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
    try @graph.StereoDsp::compile(controlled(document), context) catch {
      _ => true
    } noraise {
      _ => false
    },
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

  ignore(@graph.StereoDsp::compile(controlled(document), context))
}
