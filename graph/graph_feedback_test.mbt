///|
test "compiled dsp resolves simple mono feedback cycle via z^-1 insertion" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("mix", @graph.DspNode::mix("constant", "gain")),
    ("gain", @graph.DspNode::gain("mix", HALF_GAIN)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)

  assert_true((output.get(0) - HALF_GAIN).abs() < 0.000000001)
  assert_true((output.get(1) - 0.75).abs() < 0.000000001)
  assert_true((output.get(2) - 0.875).abs() < 0.000000001)
  assert_true((output.get(3) - 0.9375).abs() < 0.000000001)
}

///|
test "compiled dsp runtime gain update retunes accepted feedback cycle" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("mix", @graph.DspNode::mix("constant", "gain")),
    ("gain", @graph.DspNode::gain("mix", HALF_GAIN)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let baseline_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let retuned_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, baseline_output)
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "gain",
        @graph.GraphParamSlot::Value0,
        QUARTER_SAMPLE,
      ),
    )
    is Ok(_),
  )
  compiled.process(context, retuned_output)

  assert_true((baseline_output.get(3) - 0.9375).abs() < 0.000000001)
  assert_true((retuned_output.get(0) - 0.484375).abs() < 0.000000001)
  assert_true((retuned_output.get(1) - 0.37109375).abs() < 0.000000001)
  assert_true((retuned_output.get(2) - 0.3427734375).abs() < 0.000000001)
  assert_true((retuned_output.get(3) - 0.335693359375).abs() < 0.000000001)
}

///|
test "compiled dsp resolves multiple mono feedback edges from one source" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("gain1", @graph.DspNode::gain("mix2", HALF_GAIN)),
    ("gain2", @graph.DspNode::gain("mix2", QUARTER_SAMPLE)),
    ("mix1", @graph.DspNode::mix("constant", "gain1")),
    ("mix2", @graph.DspNode::mix("mix1", "gain2")),
    ("out", @graph.DspNode::output("mix2")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)

  assert_true((output.get(0) - UNIT_SAMPLE).abs() < 0.000000001)
  assert_true((output.get(1) - 1.75).abs() < 0.000000001)
  assert_true((output.get(2) - 2.3125).abs() < 0.000000001)
  assert_true((output.get(3) - 2.734375).abs() < 0.000000001)
}

///|
test "compiled dsp runtime delay update matches fixed feedback loop compile" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let runtime_document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("mix", @graph.DspNode::mix("constant", "gain")),
    (
      "delay",
      @graph.DspNode::delay(
        input="mix",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=0,
      ),
    ),
    ("gain", @graph.DspNode::gain("delay", HALF_GAIN)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let fixed_document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("mix", @graph.DspNode::mix("constant", "gain")),
    (
      "delay",
      @graph.DspNode::delay(
        input="mix",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=DELAY_SAMPLES,
      ),
    ),
    ("gain", @graph.DspNode::gain("delay", HALF_GAIN)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let runtime_compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(runtime_document),
    context,
  ).unwrap()
  let fixed_compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(fixed_document),
    context,
  ).unwrap()
  let runtime_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let fixed_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    runtime_compiled.apply_control(
      @graph.GraphControl::set_param(
        "delay",
        @graph.GraphParamSlot::DelaySamples,
        DELAY_SAMPLES_DOUBLE,
      ),
    )
    is Ok(_),
  )
  runtime_compiled.process(context, runtime_output)
  fixed_compiled.process(context, fixed_output)

  @debug.assert_eq(runtime_output.get(0), ZERO_SAMPLE)
  @debug.assert_eq(runtime_output.get(1), ZERO_SAMPLE)
  @debug.assert_eq(runtime_output.get(2), HALF_GAIN)
  @debug.assert_eq(runtime_output.get(3), HALF_GAIN)
  for index = 0; index < runtime_output.length(); index = index + 1 {
    assert_true(
      (runtime_output.get(index) - fixed_output.get(index)).abs() < 0.000000001,
    )
  }
}

///|
test "compiled dsp runtime biquad update matches fixed feedback loop compile" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let retuned_cutoff = 4000.0
  let runtime_document = @graph.GraphDocument::of([
    ("osc", @graph.DspNode::oscillator(Waveform::Sine, OSCILLATOR_FREQ)),
    ("mix", @graph.DspNode::mix("osc", "gain")),
    (
      "filter",
      @graph.DspNode::biquad(
        input="mix",
        mode=BiquadMode::LowPass,
        cutoff_hz=LOWPASS_CUTOFF,
        q=LOWPASS_Q,
      ),
    ),
    ("gain", @graph.DspNode::gain("filter", HALF_GAIN)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let fixed_document = @graph.GraphDocument::of([
    ("osc", @graph.DspNode::oscillator(Waveform::Sine, OSCILLATOR_FREQ)),
    ("mix", @graph.DspNode::mix("osc", "gain")),
    (
      "filter",
      @graph.DspNode::biquad(
        input="mix",
        mode=BiquadMode::LowPass,
        cutoff_hz=retuned_cutoff,
        q=LOWPASS_Q,
      ),
    ),
    ("gain", @graph.DspNode::gain("filter", HALF_GAIN)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let runtime_compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(runtime_document),
    context,
  ).unwrap()
  let fixed_compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(fixed_document),
    context,
  ).unwrap()
  let runtime_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let fixed_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    runtime_compiled.apply_control(
      @graph.GraphControl::set_param(
        "filter",
        @graph.GraphParamSlot::Value0,
        retuned_cutoff,
      ),
    )
    is Ok(_),
  )
  runtime_compiled.process(context, runtime_output)
  fixed_compiled.process(context, fixed_output)

  assert_true(runtime_output.any(sample => sample != ZERO_SAMPLE))
  for index = 0; index < runtime_output.length(); index = index + 1 {
    assert_true(
      (runtime_output.get(index) - fixed_output.get(index)).abs() < 0.000000001,
    )
  }
}

///|
test "compiled stereo dsp resolves mono feedback cycle before pan via z^-1 insertion" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("mix", @graph.DspNode::mix("constant", "gain")),
    ("gain", @graph.DspNode::gain("mix", HALF_GAIN)),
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

  assert_true(
    (left_output.get(0) - HALF_GAIN * PAN_CENTER_GAIN).abs() < 0.000000001,
  )
  assert_true((left_output.get(1) - 0.75 * PAN_CENTER_GAIN).abs() < 0.000000001)
  assert_true(
    (left_output.get(2) - 0.875 * PAN_CENTER_GAIN).abs() < 0.000000001,
  )
  assert_true(
    (left_output.get(3) - 0.9375 * PAN_CENTER_GAIN).abs() < 0.000000001,
  )
  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    assert_true(
      (left_output.get(index) - right_output.get(index)).abs() < 0.000000001,
    )
  }
}

///|
test "compiled stereo dsp runtime gain update retunes accepted mono feedback cycle" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("mix", @graph.DspNode::mix("constant", "gain")),
    ("gain", @graph.DspNode::gain("mix", HALF_GAIN)),
    ("pan", @graph.DspNode::pan("gain", PAN_CENTER)),
    ("out", @graph.DspNode::stereo_output("pan")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let baseline_left = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let baseline_right = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let retuned_left = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let retuned_right = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, baseline_left, baseline_right)
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "gain",
        @graph.GraphParamSlot::Value0,
        QUARTER_SAMPLE,
      ),
    )
    is Ok(_),
  )
  compiled.process(context, retuned_left, retuned_right)

  assert_true(
    (retuned_left.get(0) - 0.484375 * PAN_CENTER_GAIN).abs() < 0.000000001,
  )
  assert_true(
    (retuned_left.get(1) - 0.37109375 * PAN_CENTER_GAIN).abs() < 0.000000001,
  )
  assert_true(
    (retuned_left.get(2) - 0.3427734375 * PAN_CENTER_GAIN).abs() < 0.000000001,
  )
  assert_true(
    (retuned_left.get(3) - 0.335693359375 * PAN_CENTER_GAIN).abs() < 0.000000001,
  )
  assert_true(retuned_left.get(0) < baseline_left.get(3))
  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    assert_true(
      (retuned_left.get(index) - retuned_right.get(index)).abs() < 0.000000001,
    )
  }
}

///|
test "compiled dsp accepts direct self-feedback with zero-initialized z^-1 state" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("gain", @graph.DspNode::gain("gain", HALF_GAIN)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)

  @debug.assert_eq(output.get(0), ZERO_SAMPLE)
  @debug.assert_eq(output.get(1), ZERO_SAMPLE)
  @debug.assert_eq(output.get(2), ZERO_SAMPLE)
  @debug.assert_eq(output.get(3), ZERO_SAMPLE)
}

///|
test "compiled dsp rejects feedback cycles through output document" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("out", @graph.DspNode::output("gain")),
    ("gain", @graph.DspNode::gain("out", HALF_GAIN)),
  ])

  assert_true(
    @graph.Dsp::compile(@graph.AnalyzedGraph::analyze(document), context)
    is None,
  )
}

///|
test "compiled dsp accepts stereo-involved feedback cycles via self-registers" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("mixdown", PAN_CENTER)),
    ("mixdown", @graph.DspNode::stereo_mixdown("pan")),
    ("out", @graph.DspNode::output("mixdown")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  )
  assert_true(compiled is Some(_))
  let compiled = compiled.unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  compiled.process(context, output)
  // Output should be finite and bounded
  assert_true(output.every(sample => !sample.is_nan() && !sample.is_inf()))
}

///|
test "compiled stereo dsp accepts stereo-shaped feedback edges via self-registers" {
  // Stereo feedback cycle: constant -> mix -> gain -> pan -> stereo_gain ->
  // mixdown, with mixdown feeding back to mix (slot 1). The cycle crosses the
  // mono/stereo boundary. The output reads stereo_gain; mixdown exists only
  // for the mono feedback path, so the back-edge is mono to mono.
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("mix", @graph.DspNode::mix("constant", "mixdown")),
    ("gain", @graph.DspNode::gain("mix", HALF_GAIN)),
    ("pan", @graph.DspNode::pan("gain", PAN_CENTER)),
    ("stereo_gain", @graph.DspNode::stereo_gain(input="pan", amount=HALF_GAIN)),
    ("mixdown", @graph.DspNode::stereo_mixdown("stereo_gain")),
    ("out", @graph.DspNode::stereo_output("stereo_gain")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  )
  assert_true(compiled is Some(_))
  let compiled = compiled.unwrap()
  let left_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let right_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  compiled.process(context, left_output, right_output)
  // Output should be finite and bounded
  assert_true(left_output.every(sample => !sample.is_nan() && !sample.is_inf()))
  assert_true(
    right_output.every(sample => !sample.is_nan() && !sample.is_inf()),
  )
  // Output should have non-zero values (the constant propagates through)
  assert_true(left_output.any(sample => sample != ZERO_SAMPLE))
}

///|
test "self-register fields initialized for acyclic graph" {
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(440.0)),
    ("osc", @graph.DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", @graph.DspNode::output("osc")),
  ])
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    ctx,
  ).unwrap()
  let buf = AudioBuffer::filled(128)
  compiled.process(ctx, buf)
  // Acyclic graph should process normally — oscillator produces non-zero output
  assert_true(buf.any(sample => sample != 0.0))
}

///|
test "self-register: mono self-feedback produces bounded recurrence" {
  // A Gain node feeding back to itself with gain < 1 should decay to zero.
  // Graph: constant -> mix -> gain -> out, back-edge gain -> mix (slot 1).
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("mix", @graph.DspNode::mix("constant", "gain")),
    ("gain", @graph.DspNode::gain("mix", HALF_GAIN)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)

  // First sample: Mix(1.0, self_values[gain]=0.0) = 1.0, then Gain(1.0*0.5) = 0.5
  assert_true((output.get(0) - HALF_GAIN).abs() < 0.000000001)
  // Recurrence converges: 0.5, 0.75, 0.875, 0.9375
  assert_true((output.get(1) - 0.75).abs() < 0.000000001)
  assert_true((output.get(2) - 0.875).abs() < 0.000000001)
  assert_true((output.get(3) - 0.9375).abs() < 0.000000001)
  // All samples are finite and bounded
  assert_true(
    output.every(sample => {
      !sample.is_nan() && !sample.is_inf() && sample.abs() <= 2.0
    }),
  )
}

///|
test "self-register: stereo feedback via self-registers" {
  // Mono Gain -> Mix feedback followed by stereo panning.
  // The back-edge reads the previous sample's Gain output.
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("mix", @graph.DspNode::mix("constant", "gain")),
    ("gain", @graph.DspNode::gain("mix", HALF_GAIN)),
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

  // Same recurrence as mono: gain output = 0.5, 0.75, 0.875, 0.9375
  // After pan at center, both channels get value * PAN_CENTER_GAIN
  assert_true(
    (left_output.get(0) - HALF_GAIN * PAN_CENTER_GAIN).abs() < 0.000000001,
  )
  assert_true((left_output.get(1) - 0.75 * PAN_CENTER_GAIN).abs() < 0.000000001)
  assert_true(
    (left_output.get(2) - 0.875 * PAN_CENTER_GAIN).abs() < 0.000000001,
  )
  assert_true(
    (left_output.get(3) - 0.9375 * PAN_CENTER_GAIN).abs() < 0.000000001,
  )
  // Left and right should be equal at center pan
  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    assert_true(
      (left_output.get(index) - right_output.get(index)).abs() < 0.000000001,
    )
  }
}

///|
test "self-register: mixed-shape feedback across mono/stereo boundary" {
  // mono -> Pan -> stereo -> StereoMixDown -> Gain -> mono, with Gain feeding
  // back to Mix. The cycle crosses the mono/stereo boundary via Pan and
  // StereoMixDown.
  // Back-edge: gain -> mix on slot 1.
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("mix", @graph.DspNode::mix("constant", "gain")),
    ("pan", @graph.DspNode::pan("mix", PAN_CENTER)),
    ("mixdown", @graph.DspNode::stereo_mixdown("pan")),
    ("gain", @graph.DspNode::gain("mixdown", HALF_GAIN)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  )
  assert_true(compiled is Some(_))
  let compiled = compiled.unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  compiled.process(context, output)

  // All output should be finite and bounded
  assert_true(
    output.every(sample => {
      !sample.is_nan() && !sample.is_inf() && sample.abs() <= 2.0
    }),
  )
  // The recurrence converges because gain < 1.
  // Sample 0: Mix(1.0, 0.0)=1.0 -> Pan -> MixDown(0.707) -> Gain(0.3535)
  // Sample 1: Mix(1.0, 0.3535)=1.3535 -> Pan -> MixDown(0.957) -> Gain(0.4785)
  // ...converging toward a stable value
  assert_true(output.get(0) > 0.0)
  assert_true(output.get(1) > output.get(0))
}

///|
test "feedback clip and mul exercise inline feedback computations" {
  // Exercises Clip and Mul within a feedback loop — both use inline
  // computation in the feedback dispatch (clip_feedback_sample, input0*input1)
  // rather than delegating to .tick(). This test catches semantic drift
  // between the block and feedback dispatch for these node kinds.
  //
  // Graph: constant1 -> mix -> mul(mix, constant2) -> clip -> out, with the
  // back-edge clip -> mix on slot 1; mul by 0.5 stands in for a gain.
  //
  // Analytical per-sample recurrence:
  //   s[0]: Mix(1.0, 0.0) = 1.0, Mul(1.0*0.5) = 0.5, Clip(0.5, 0.8) = 0.5
  //   s[1]: Mix(1.0, 0.5) = 1.5, Mul(1.5*0.5) = 0.75, Clip(0.75, 0.8) = 0.75
  //   s[2]: Mix(1.0, 0.75)= 1.75, Mul(1.75*0.5)= 0.875, Clip(0.875, 0.8) = 0.8
  //   s[3]: Mix(1.0, 0.8) = 1.8, Mul(1.8*0.5) = 0.9, Clip(0.9, 0.8) = 0.8
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let document = @graph.GraphDocument::of([
    ("constant1", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("mix", @graph.DspNode::mix("constant1", "clip")),
    ("constant2", @graph.DspNode::constant(HALF_GAIN)),
    ("mul", @graph.DspNode::mul("mix", "constant2")),
    ("clip", @graph.DspNode::clip("mul", 0.8)),
    ("out", @graph.DspNode::output("clip")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(document),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)

  assert_true((output.get(0) - 0.5).abs() < 0.000000001)
  assert_true((output.get(1) - 0.75).abs() < 0.000000001)
  assert_true((output.get(2) - 0.8).abs() < 0.000000001)
  assert_true((output.get(3) - 0.8).abs() < 0.000000001)
}
