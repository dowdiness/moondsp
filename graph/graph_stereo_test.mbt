///|
test "compiled stereo dsp pans mono input to stereo output" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", PAN_CENTER)),
    ("out", @graph.DspNode::output("pan")),
  ])
  let compiled = @graph.StereoDsp::compile(controlled(document), context)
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
    ("stereo_gain", @graph.DspNode::gain("pan", HALF_GAIN)),
    ("out", @graph.DspNode::output("stereo_gain")),
  ])
  let compiled = @graph.StereoDsp::compile(controlled(document), context)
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
    ("out", @graph.DspNode::output("pan")),
  ])
  let compiled = @graph.StereoDsp::compile(controlled(document), context)
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, left_output, right_output)
  assert_true((left_output.get(0) - 1.5 * PAN_CENTER_GAIN).abs() < 0.000000001)
  assert_true((right_output.get(0) - 1.5 * PAN_CENTER_GAIN).abs() < 0.000000001)

  assert_true(
    compiled.set(Ctl::Param("gain", @graph.GraphParam::Amount), 2.0) is None,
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
    ("stereo_clip", @graph.DspNode::clip("pan", STEREO_CLIP_THRESHOLD)),
    ("out", @graph.DspNode::output("stereo_clip")),
  ])
  let compiled = @graph.StereoDsp::compile(controlled(document), context)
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
      @graph.DspNode::biquad(
        input="pan",
        mode=BiquadMode::LowPass,
        cutoff_hz=LOWPASS_CUTOFF,
        q=LOWPASS_Q,
      ),
    ),
    ("out", @graph.DspNode::output("stereo_filter")),
  ])
  let compiled = @graph.StereoDsp::compile(controlled(document), context)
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
    ("stereo_gain", @graph.DspNode::gain("pan", HALF_GAIN)),
    ("out", @graph.DspNode::output("stereo_gain")),
  ])
  let compiled = @graph.StereoDsp::compile(controlled(document), context)
  let compiled_template = @graph.StereoDsp::compile(
    controlled(document),
    context,
  )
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
      @graph.DspNode::delay(input="pan", max_delay=MAX_DELAY, delay=DELAY_TIME),
    ),
    ("out", @graph.DspNode::output("stereo_delay")),
  ])
  let compiled = @graph.StereoDsp::compile(controlled(document), context)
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
    ("out", @graph.DspNode::output("pan")),
  ])
  let compiled = @graph.StereoDsp::compile(controlled(document), context)
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.set(Ctl::Param("pan", @graph.GraphParam::Position), PAN_HARD_RIGHT)
    is None,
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
    ("stereo_gain", @graph.DspNode::gain("pan", UNIT_SAMPLE)),
    ("stereo_clip", @graph.DspNode::clip("stereo_gain", UNIT_SAMPLE)),
    ("out", @graph.DspNode::output("stereo_clip")),
  ])
  let compiled = @graph.StereoDsp::compile(controlled(document), context)
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.set(
      Ctl::Param("stereo_gain", @graph.GraphParam::Amount),
      HALF_GAIN,
    )
    is None,
  )
  assert_true(
    compiled.set(
      Ctl::Param("stereo_clip", @graph.GraphParam::Threshold),
      STEREO_CLIP_THRESHOLD,
    )
    is None,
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
      @graph.DspNode::biquad(
        input="pan",
        mode=BiquadMode::LowPass,
        cutoff_hz=LOWPASS_CUTOFF,
        q=LOWPASS_Q,
      ),
    ),
    ("out", @graph.DspNode::output("stereo_filter")),
  ])
  let compiled = @graph.StereoDsp::compile(controlled(document), context)
  let baseline_left = AudioBuffer::filled(LARGE_BLOCK_SIZE)
  let baseline_right = AudioBuffer::filled(LARGE_BLOCK_SIZE)
  let retuned_left = AudioBuffer::filled(LARGE_BLOCK_SIZE)
  let retuned_right = AudioBuffer::filled(LARGE_BLOCK_SIZE)

  compiled.process(context, baseline_left, baseline_right)
  assert_true(
    compiled.set(
      Ctl::Param("stereo_filter", @graph.GraphParam::Cutoff),
      HALF_GAIN * LOWPASS_CUTOFF,
    )
    is None,
  )
  assert_true(
    compiled.set(Ctl::Param("stereo_filter", @graph.GraphParam::Q), 1.2) is None,
  )
  compiled.process(context, retuned_left, retuned_right)

  assert_true(retuned_left.get(0) != baseline_left.get(0))
  assert_true(retuned_right.get(0) != baseline_right.get(0))
}

///|
test "compiled dsp reset restores runtime stereo biquad parameters" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=LARGE_BLOCK_SIZE,
  )
  // A stereo filter folded down to a mono graph, which can be reset.
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", 0.5)),
    (
      "stereo_filter",
      @graph.DspNode::biquad(
        input="pan",
        mode=BiquadMode::LowPass,
        cutoff_hz=LOWPASS_CUTOFF,
        q=LOWPASS_Q,
      ),
    ),
    ("mono", @graph.DspNode::stereo_mixdown("stereo_filter")),
    ("out", @graph.DspNode::output("mono")),
  ])
  let expected = AudioBuffer::filled(LARGE_BLOCK_SIZE)
  @graph.Dsp::compile(controlled(document), context).process(context, expected)
  let compiled = @graph.Dsp::compile(controlled(document), context)
  let output = AudioBuffer::filled(LARGE_BLOCK_SIZE)

  assert_true(
    compiled.set(
      Ctl::Param("stereo_filter", @graph.GraphParam::Cutoff),
      HALF_GAIN * LOWPASS_CUTOFF,
    )
    is None,
  )
  assert_true(
    compiled.set(Ctl::Param("stereo_filter", @graph.GraphParam::Q), 1.2) is None,
  )
  compiled.process(context, output)
  assert_true(output.get(1) != expected.get(1))
  compiled.reset_runtime_state()
  compiled.process(context, output)

  for index in 0..<LARGE_BLOCK_SIZE {
    @debug.assert_eq(output.get(index), expected.get(index))
  }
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
      @graph.DspNode::delay(input="pan", max_delay=MAX_DELAY, delay=0.0),
    ),
    ("out", @graph.DspNode::output("stereo_delay")),
  ])
  let compiled = @graph.StereoDsp::compile(controlled(document), context)
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.set(
      Ctl::Param("stereo_delay", @graph.GraphParam::DelayTime),
      DELAY_TIME,
    )
    is None,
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
      @graph.DspNode::delay(input="pan", max_delay=MAX_DELAY, delay=DELAY_TIME),
    ),
    ("out", @graph.DspNode::output("stereo_delay")),
  ])
  let baseline = @graph.StereoDsp::compile(controlled(document), context)
  let retuned = @graph.StereoDsp::compile(controlled(document), context)
  let baseline_left = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let baseline_right = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let retuned_left = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let retuned_right = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  baseline.process(context, baseline_left, baseline_right)
  retuned.process(context, retuned_left, retuned_right)
  assert_true(
    retuned.set(
      Ctl::Param("stereo_delay", @graph.GraphParam::Feedback),
      DELAY_FEEDBACK,
    )
    is None,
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
    ("out", @graph.DspNode::output("pan")),
  ])
  let compiled = @graph.StereoDsp::compile(controlled(document), context)
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.set_all(
      staged(key => compiled.slot(key), [
        (Ctl::Param("constant", @graph.GraphParam::Value), HALF_GAIN),
        (Ctl::Param("pan", @graph.GraphParam::Position), PAN_CENTER),
      ]),
    )
    is None,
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
test "compiled stereo dsp rejects out-of-bounds delay time via set_param" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", ZERO_SAMPLE)),
    (
      "stereo_delay",
      @graph.DspNode::delay(input="pan", max_delay=MAX_DELAY, delay=DELAY_TIME),
    ),
    ("out", @graph.DspNode::output("stereo_delay")),
  ])
  let compiled = @graph.StereoDsp::compile(controlled(document), context)

  // A negative delay time must be rejected
  assert_true(
    compiled.set(
      Ctl::Param("stereo_delay", @graph.GraphParam::DelayTime),
      -1.0 / STANDARD_SAMPLE_RATE,
    )
    is Some(_),
  )
  // Exceeding max must be rejected
  assert_true(
    compiled.set(
      Ctl::Param("stereo_delay", @graph.GraphParam::DelayTime),
      5.0 / STANDARD_SAMPLE_RATE,
    )
    is Some(_),
  )
  // Valid value must be accepted
  assert_true(
    compiled.set(
      Ctl::Param("stereo_delay", @graph.GraphParam::DelayTime),
      3.0 / STANDARD_SAMPLE_RATE,
    )
    is None,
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
  let compiled = @graph.Dsp::compile(controlled(document), context)
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)

  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    assert_true((output.get(index) - PAN_CENTER_GAIN).abs() < 0.000000001)
  }
  assert_true(
    compiled.set(Ctl::Param("mixdown", @graph.GraphParam::Amount), 1.0)
    is Some(_),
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
    ("stereo_gain", @graph.DspNode::gain("pan", UNIT_SAMPLE)),
    ("stereo_clip", @graph.DspNode::clip("stereo_gain", UNIT_SAMPLE)),
    ("mixdown", @graph.DspNode::stereo_mixdown("stereo_clip")),
    ("out", @graph.DspNode::output("mixdown")),
  ])
  let compiled = @graph.Dsp::compile(controlled(document), context)
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.set(
      Ctl::Param("stereo_gain", @graph.GraphParam::Amount),
      HALF_GAIN,
    )
    is None,
  )
  assert_true(
    compiled.set(
      Ctl::Param("stereo_clip", @graph.GraphParam::Threshold),
      STEREO_CLIP_THRESHOLD,
    )
    is None,
  )
  compiled.process(context, output)

  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    @debug.assert_eq(output.get(index), STEREO_CLIP_THRESHOLD)
  }
  assert_true(
    compiled.set_all(
      staged(key => compiled.slot(key), [
        (Ctl::Param("stereo_gain", @graph.GraphParam::Amount), UNIT_SAMPLE),
        (Ctl::Param("stereo_clip", @graph.GraphParam::Threshold), UNIT_SAMPLE),
      ]),
    )
    is None,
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
      @graph.DspNode::biquad(
        input="pan",
        mode=BiquadMode::LowPass,
        cutoff_hz=LOWPASS_CUTOFF,
        q=LOWPASS_Q,
      ),
    ),
    ("mixdown", @graph.DspNode::stereo_mixdown("stereo_filter")),
    ("out", @graph.DspNode::output("mixdown")),
  ])
  let compiled = @graph.Dsp::compile(controlled(document), context)
  let output = AudioBuffer::filled(LARGE_BLOCK_SIZE)

  assert_true(
    compiled.set(
      Ctl::Param("stereo_filter", @graph.GraphParam::Cutoff),
      HALF_GAIN * LOWPASS_CUTOFF,
    )
    is None,
  )
  assert_true(
    compiled.set(Ctl::Param("stereo_filter", @graph.GraphParam::Q), 1.2) is None,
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
      @graph.DspNode::delay(input="pan", max_delay=MAX_DELAY, delay=DELAY_TIME),
    ),
    ("mixdown", @graph.DspNode::stereo_mixdown("stereo_delay")),
    ("out", @graph.DspNode::output("mixdown")),
  ])
  let compiled = @graph.Dsp::compile(controlled(document), context)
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
      @graph.DspNode::delay(input="pan", max_delay=MAX_DELAY, delay=0.0),
    ),
    ("mixdown", @graph.DspNode::stereo_mixdown("stereo_delay")),
    ("out", @graph.DspNode::output("mixdown")),
  ])
  let compiled = @graph.Dsp::compile(controlled(document), context)
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.set(
      Ctl::Param("stereo_delay", @graph.GraphParam::DelayTime),
      DELAY_TIME,
    )
    is None,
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
      @graph.DspNode::delay(input="pan", max_delay=MAX_DELAY, delay=DELAY_TIME),
    ),
    ("mixdown", @graph.DspNode::stereo_mixdown("stereo_delay")),
    ("out", @graph.DspNode::output("mixdown")),
  ])
  let baseline = @graph.Dsp::compile(controlled(document), context)
  let retuned = @graph.Dsp::compile(controlled(document), context)
  let baseline_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let retuned_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  baseline.process(context, baseline_output)
  retuned.process(context, retuned_output)
  assert_true(
    retuned.set(
      Ctl::Param("stereo_delay", @graph.GraphParam::Feedback),
      DELAY_FEEDBACK,
    )
    is None,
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
    ("out", @graph.DspNode::output("pan")),
  ])
  let compiled = @graph.StereoDsp::compile(controlled(document), context)
  let left = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  compiled.process(context, left, right)
  @debug.assert_eq(compiled.last_sanitized_count(), 0)
}
