///|
test "compiled stereo dsp pans mono input to stereo output" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    ("out", @graph.DspNode::stereo_output("pan")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, left_output, right_output)

  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    assert_true((left_output.get(index) - PAN_CENTER_GAIN).abs() < 0.000000001)
    assert_true((right_output.get(index) - PAN_CENTER_GAIN).abs() < 0.000000001)
  }
}

///|
test "compiled stereo dsp applies stereo gain after pan" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    ("stereo_gain", @graph.DspNode::stereo_gain(input="pan", amount=HALF_GAIN)),
    ("out", @graph.DspNode::stereo_output("stereo_gain")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, left_output, right_output)

  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    assert_true(
      (left_output.get(index) - HALF_GAIN * PAN_CENTER_GAIN).abs() < 0.000000001,
    )
    assert_true(
      (right_output.get(index) - HALF_GAIN * PAN_CENTER_GAIN).abs() <
      0.000000001,
    )
  }
}

///|
test "compiled stereo dsp preserves constant-fed mono gain controls" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(3.0)),
    ("gain", @graph.DspNode::gain("constant", 0.5)),
    ("pan", @graph.DspNode::pan("gain", PAN_CENTER)),
    ("out", @graph.DspNode::stereo_output("pan")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, left_output, right_output)
  assert_true((left_output.get(0) - 1.5 * PAN_CENTER_GAIN).abs() < 0.000000001)
  assert_true((right_output.get(0) - 1.5 * PAN_CENTER_GAIN).abs() < 0.000000001)

  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param("gain", @graph.GraphParamSlot::Value0, 2.0),
    )
    is Ok(_),
  )
  compiled.process(context, left_output, right_output)

  for index in 0..<SMALL_BLOCK_SIZE {
    assert_true(
      (left_output.get(index) - 6.0 * PAN_CENTER_GAIN).abs() < 0.000000001,
    )
    assert_true(
      (right_output.get(index) - 6.0 * PAN_CENTER_GAIN).abs() < 0.000000001,
    )
  }
}

///|
test "compiled stereo dsp applies stereo clip after pan" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    (
      "stereo_clip",
      @graph.DspNode::stereo_clip(input="pan", threshold=STEREO_CLIP_THRESHOLD),
    ),
    ("out", @graph.DspNode::stereo_output("stereo_clip")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, left_output, right_output)

  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    @debug.assert_eq(left_output.get(index), STEREO_CLIP_THRESHOLD)
    @debug.assert_eq(right_output.get(index), STEREO_CLIP_THRESHOLD)
  }
}

///|
test "compiled stereo dsp applies stereo biquad after pan" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=LARGE_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    (
      "stereo_filter",
      @graph.DspNode::stereo_biquad(
        input="pan",
        mode=BiquadMode::LowPass,
        cutoff_hz=LOWPASS_CUTOFF,
        q=LOWPASS_Q,
      ),
    ),
    ("out", @graph.DspNode::stereo_output("stereo_filter")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let left_output = AudioBuffer::filled(LARGE_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(LARGE_BLOCK_SIZE)

  compiled.process(context, left_output, right_output)

  assert_true(left_output.get(0) > ZERO_SAMPLE)
  assert_true(left_output.get(0) < PAN_CENTER_GAIN)
  assert_true(left_output.get(1) > left_output.get(0))
  assert_true(right_output.get(0) > ZERO_SAMPLE)
  assert_true((left_output.get(0) - right_output.get(0)).abs() < 0.000000001)
  assert_true((left_output.get(1) - right_output.get(1)).abs() < 0.000000001)
}

///|
test "compiled stereo dsp compile matches compile output" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    ("stereo_gain", @graph.DspNode::stereo_gain(input="pan", amount=HALF_GAIN)),
    ("out", @graph.DspNode::stereo_output("stereo_gain")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let compiled_template = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let left = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let template_left = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let template_right = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, left, right)
  compiled_template.process(context, template_left, template_right)

  for i in 0..<SMALL_BLOCK_SIZE {
    @debug.assert_eq(template_left.get(i), left.get(i))
    @debug.assert_eq(template_right.get(i), right.get(i))
  }
}

///|
test "compiled stereo dsp applies stereo delay after pan" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    (
      "stereo_delay",
      @graph.DspNode::stereo_delay(
        input="pan",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=DELAY_SAMPLES,
      ),
    ),
    ("out", @graph.DspNode::stereo_output("stereo_delay")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, left_output, right_output)

  @debug.assert_eq(left_output.get(0), ZERO_SAMPLE)
  @debug.assert_eq(left_output.get(1), ZERO_SAMPLE)
  assert_true((left_output.get(2) - PAN_CENTER_GAIN).abs() < 0.000000001)
  assert_true((left_output.get(3) - PAN_CENTER_GAIN).abs() < 0.000000001)
  @debug.assert_eq(right_output.get(0), ZERO_SAMPLE)
  @debug.assert_eq(right_output.get(1), ZERO_SAMPLE)
  assert_true((right_output.get(2) - PAN_CENTER_GAIN).abs() < 0.000000001)
  assert_true((right_output.get(3) - PAN_CENTER_GAIN).abs() < 0.000000001)
}

///|
test "compiled stereo dsp apply_control updates pan position" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    ("out", @graph.DspNode::stereo_output("pan")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "pan",
        @graph.GraphParamSlot::Value0,
        PAN_HARD_RIGHT,
      ),
    )
    is Ok(_),
  )
  compiled.process(context, left_output, right_output)

  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    @debug.assert_eq(left_output.get(index), ZERO_SAMPLE)
    @debug.assert_eq(right_output.get(index), UNIT_SAMPLE)
  }
}

///|
test "compiled stereo dsp runtime params update stereo gain and clip" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    (
      "stereo_gain",
      @graph.DspNode::stereo_gain(input="pan", amount=UNIT_SAMPLE),
    ),
    (
      "stereo_clip",
      @graph.DspNode::stereo_clip(input="stereo_gain", threshold=UNIT_SAMPLE),
    ),
    ("out", @graph.DspNode::stereo_output("stereo_clip")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "stereo_gain",
        @graph.GraphParamSlot::Value0,
        HALF_GAIN,
      ),
    )
    is Ok(_),
  )
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "stereo_clip",
        @graph.GraphParamSlot::Value0,
        STEREO_CLIP_THRESHOLD,
      ),
    )
    is Ok(_),
  )
  compiled.process(context, left_output, right_output)

  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    @debug.assert_eq(left_output.get(index), STEREO_CLIP_THRESHOLD)
    @debug.assert_eq(right_output.get(index), STEREO_CLIP_THRESHOLD)
  }
}

///|
test "compiled stereo dsp runtime params update stereo biquad" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=LARGE_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    (
      "stereo_filter",
      @graph.DspNode::stereo_biquad(
        input="pan",
        mode=BiquadMode::LowPass,
        cutoff_hz=LOWPASS_CUTOFF,
        q=LOWPASS_Q,
      ),
    ),
    ("out", @graph.DspNode::stereo_output("stereo_filter")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let baseline_left = AudioBuffer::filled(LARGE_BLOCK_SIZE)
  let baseline_right = AudioBuffer::filled(LARGE_BLOCK_SIZE)
  let retuned_left = AudioBuffer::filled(LARGE_BLOCK_SIZE)
  let retuned_right = AudioBuffer::filled(LARGE_BLOCK_SIZE)

  compiled.process(context, baseline_left, baseline_right)
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "stereo_filter",
        @graph.GraphParamSlot::Value0,
        HALF_GAIN * LOWPASS_CUTOFF,
      ),
    )
    is Ok(_),
  )
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "stereo_filter",
        @graph.GraphParamSlot::Value1,
        1.2,
      ),
    )
    is Ok(_),
  )
  compiled.process(context, retuned_left, retuned_right)

  assert_true(retuned_left.get(0) != baseline_left.get(0))
  assert_true(retuned_right.get(0) != baseline_right.get(0))
}

///|
test "compiled stereo dsp runtime params update stereo delay" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    (
      "stereo_delay",
      @graph.DspNode::stereo_delay(
        input="pan",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=0,
      ),
    ),
    ("out", @graph.DspNode::stereo_output("stereo_delay")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "stereo_delay",
        @graph.GraphParamSlot::DelaySamples,
        DELAY_SAMPLES_DOUBLE,
      ),
    )
    is Ok(_),
  )
  compiled.process(context, left_output, right_output)

  @debug.assert_eq(left_output.get(0), ZERO_SAMPLE)
  @debug.assert_eq(left_output.get(1), ZERO_SAMPLE)
  assert_true((left_output.get(2) - PAN_CENTER_GAIN).abs() < 0.000000001)
  assert_true((left_output.get(3) - PAN_CENTER_GAIN).abs() < 0.000000001)
  @debug.assert_eq(right_output.get(0), ZERO_SAMPLE)
  @debug.assert_eq(right_output.get(1), ZERO_SAMPLE)
  assert_true((right_output.get(2) - PAN_CENTER_GAIN).abs() < 0.000000001)
  assert_true((right_output.get(3) - PAN_CENTER_GAIN).abs() < 0.000000001)
}

///|
test "compiled stereo dsp runtime params update stereo delay feedback" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    (
      "stereo_delay",
      @graph.DspNode::stereo_delay(
        input="pan",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=DELAY_SAMPLES,
      ),
    ),
    ("out", @graph.DspNode::stereo_output("stereo_delay")),
  ])
  let baseline = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let retuned = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let baseline_left = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let baseline_right = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let retuned_left = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let retuned_right = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  baseline.process(context, baseline_left, baseline_right)
  retuned.process(context, retuned_left, retuned_right)
  assert_true(
    retuned.apply_control(
      @graph.GraphControl::set_param(
        "stereo_delay",
        @graph.GraphParamSlot::Value0,
        DELAY_FEEDBACK,
      ),
    )
    is Ok(_),
  )
  baseline.process(context, baseline_left, baseline_right)
  retuned.process(context, retuned_left, retuned_right)

  assert_true((retuned_left.get(0) - baseline_left.get(0)).abs() < 0.000000001)
  assert_true(
    (retuned_right.get(0) - baseline_right.get(0)).abs() < 0.000000001,
  )
  assert_true(retuned_left.get(2) > baseline_left.get(2))
  assert_true(retuned_right.get(2) > baseline_right.get(2))
}

///|
test "compiled stereo dsp apply_controls updates pan and source together" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_HARD_LEFT)),
    ("out", @graph.DspNode::stereo_output("pan")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.apply_controls([
      @graph.GraphControl::set_param(
        "constant",
        @graph.GraphParamSlot::Value0,
        HALF_GAIN,
      ),
      @graph.GraphControl::set_param(
        "pan",
        @graph.GraphParamSlot::Value0,
        PAN_CENTER,
      ),
    ])
    is Ok(_),
  )
  compiled.process(context, left_output, right_output)

  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    assert_true(
      (left_output.get(index) - HALF_GAIN * PAN_CENTER_GAIN).abs() < 0.000000001,
    )
    assert_true(
      (right_output.get(index) - HALF_GAIN * PAN_CENTER_GAIN).abs() <
      0.000000001,
    )
  }
}

///|
test "compiled stereo dsp rejects out-of-bounds delay_samples via set_param" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", ZERO_SAMPLE)),
    (
      "stereo_delay",
      @graph.DspNode::stereo_delay(
        input="pan",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=DELAY_SAMPLES,
      ),
    ),
    ("out", @graph.DspNode::stereo_output("stereo_delay")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()

  // Negative delay_samples must be rejected
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "stereo_delay",
        @graph.GraphParamSlot::DelaySamples,
        -1.0,
      ),
    )
    is Err(_),
  )
  // Exceeding max must be rejected
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "stereo_delay",
        @graph.GraphParamSlot::DelaySamples,
        5.0,
      ),
    )
    is Err(_),
  )
  // Valid value must be accepted
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "stereo_delay",
        @graph.GraphParamSlot::DelaySamples,
        3.0,
      ),
    )
    is Ok(_),
  )
}

///|
test "compiled dsp folds stereo graph back to mono output" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    ("mixdown", @graph.DspNode::stereo_mixdown("pan")),
    ("out", @graph.DspNode::output("mixdown")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)

  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    assert_true((output.get(index) - PAN_CENTER_GAIN).abs() < 0.000000001)
  }
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "mixdown",
        @graph.GraphParamSlot::Value0,
        1.0,
      ),
    )
    is Err(_),
  )
}

///|
test "compiled dsp runtime params update stereo document before mixdown" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    (
      "stereo_gain",
      @graph.DspNode::stereo_gain(input="pan", amount=UNIT_SAMPLE),
    ),
    (
      "stereo_clip",
      @graph.DspNode::stereo_clip(input="stereo_gain", threshold=UNIT_SAMPLE),
    ),
    ("mixdown", @graph.DspNode::stereo_mixdown("stereo_clip")),
    ("out", @graph.DspNode::output("mixdown")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "stereo_gain",
        @graph.GraphParamSlot::Value0,
        HALF_GAIN,
      ),
    )
    is Ok(_),
  )
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "stereo_clip",
        @graph.GraphParamSlot::Value0,
        STEREO_CLIP_THRESHOLD,
      ),
    )
    is Ok(_),
  )
  compiled.process(context, output)

  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    @debug.assert_eq(output.get(index), STEREO_CLIP_THRESHOLD)
  }
  assert_true(
    compiled.apply_controls([
      @graph.GraphControl::set_param(
        "stereo_gain",
        @graph.GraphParamSlot::Value0,
        UNIT_SAMPLE,
      ),
      @graph.GraphControl::set_param(
        "stereo_clip",
        @graph.GraphParamSlot::Value0,
        UNIT_SAMPLE,
      ),
    ])
    is Ok(_),
  )
}

///|
test "compiled dsp runtime params update stereo biquad before mixdown" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=LARGE_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    (
      "stereo_filter",
      @graph.DspNode::stereo_biquad(
        input="pan",
        mode=BiquadMode::LowPass,
        cutoff_hz=LOWPASS_CUTOFF,
        q=LOWPASS_Q,
      ),
    ),
    ("mixdown", @graph.DspNode::stereo_mixdown("stereo_filter")),
    ("out", @graph.DspNode::output("mixdown")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(LARGE_BLOCK_SIZE)

  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "stereo_filter",
        @graph.GraphParamSlot::Value0,
        HALF_GAIN * LOWPASS_CUTOFF,
      ),
    )
    is Ok(_),
  )
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "stereo_filter",
        @graph.GraphParamSlot::Value1,
        1.2,
      ),
    )
    is Ok(_),
  )
  compiled.process(context, output)

  assert_true(output.get(0) > ZERO_SAMPLE)
  assert_true(output.get(0) < PAN_CENTER_GAIN)
  assert_true(output.get(1) > output.get(0))
}

///|
test "compiled dsp applies stereo delay before mixdown" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    (
      "stereo_delay",
      @graph.DspNode::stereo_delay(
        input="pan",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=DELAY_SAMPLES,
      ),
    ),
    ("mixdown", @graph.DspNode::stereo_mixdown("stereo_delay")),
    ("out", @graph.DspNode::output("mixdown")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)

  @debug.assert_eq(output.get(0), ZERO_SAMPLE)
  @debug.assert_eq(output.get(1), ZERO_SAMPLE)
  assert_true((output.get(2) - PAN_CENTER_GAIN).abs() < 0.000000001)
  assert_true((output.get(3) - PAN_CENTER_GAIN).abs() < 0.000000001)
}

///|
test "compiled dsp runtime params update stereo delay before mixdown" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    (
      "stereo_delay",
      @graph.DspNode::stereo_delay(
        input="pan",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=0,
      ),
    ),
    ("mixdown", @graph.DspNode::stereo_mixdown("stereo_delay")),
    ("out", @graph.DspNode::output("mixdown")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "stereo_delay",
        @graph.GraphParamSlot::DelaySamples,
        DELAY_SAMPLES_DOUBLE,
      ),
    )
    is Ok(_),
  )
  compiled.process(context, output)

  @debug.assert_eq(output.get(0), ZERO_SAMPLE)
  @debug.assert_eq(output.get(1), ZERO_SAMPLE)
  assert_true((output.get(2) - PAN_CENTER_GAIN).abs() < 0.000000001)
  assert_true((output.get(3) - PAN_CENTER_GAIN).abs() < 0.000000001)
}

///|
test "compiled dsp runtime params update stereo delay feedback before mixdown" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    (
      "stereo_delay",
      @graph.DspNode::stereo_delay(
        input="pan",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=DELAY_SAMPLES,
      ),
    ),
    ("mixdown", @graph.DspNode::stereo_mixdown("stereo_delay")),
    ("out", @graph.DspNode::output("mixdown")),
  ])
  let baseline = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let retuned = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let baseline_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let retuned_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  baseline.process(context, baseline_output)
  retuned.process(context, retuned_output)
  assert_true(
    retuned.apply_control(
      @graph.GraphControl::set_param(
        "stereo_delay",
        @graph.GraphParamSlot::Value0,
        DELAY_FEEDBACK,
      ),
    )
    is Ok(_),
  )
  baseline.process(context, baseline_output)
  retuned.process(context, retuned_output)

  assert_true((baseline_output.get(0) - PAN_CENTER_GAIN).abs() < 0.000000001)
  assert_true((baseline_output.get(1) - PAN_CENTER_GAIN).abs() < 0.000000001)
  assert_true(
    (retuned_output.get(0) - baseline_output.get(0)).abs() < 0.000000001,
  )
  assert_true(
    (retuned_output.get(1) - baseline_output.get(1)).abs() < 0.000000001,
  )
  assert_true(retuned_output.get(2) > baseline_output.get(2))
  assert_true(retuned_output.get(3) > baseline_output.get(3))
}

///|
test "stereo process: clean graph has zero sanitized count" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(1.0)),
    ("pan", @graph.DspNode::pan("constant", 0.0)),
    ("out", @graph.DspNode::stereo_output("pan")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let left = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  compiled.process(context, left, right)
  @debug.assert_eq(compiled.last_sanitized_count(), 0)
}
