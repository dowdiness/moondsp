///|
test "compiled dsp preserves constant-fed gain controls and reset" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(3.0)),
    ("gain", @graph.DspNode::gain("constant", 0.5)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)
  @debug.assert_eq(output.get(0), 1.5)

  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param("gain", @graph.GraphParamSlot::Value0, 2.0),
    )
    is Ok(_),
  )
  compiled.process(context, output)

  for index in 0..<SMALL_BLOCK_SIZE {
    @debug.assert_eq(output.get(index), 6.0)
  }

  compiled.reset_runtime_state()
  compiled.process(context, output)

  for index in 0..<SMALL_BLOCK_SIZE {
    @debug.assert_eq(output.get(index), 1.5)
  }
}

///|
test "compiled dsp preserves constant-fed clip controls" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(10.0)),
    ("clip", @graph.DspNode::clip("constant", 3.0)),
    ("out", @graph.DspNode::output("clip")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)
  @debug.assert_eq(output.get(0), 3.0)

  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param("clip", @graph.GraphParamSlot::Value0, 7.0),
    )
    is Ok(_),
  )
  compiled.process(context, output)

  for index in 0..<SMALL_BLOCK_SIZE {
    @debug.assert_eq(output.get(index), 7.0)
  }
}

///|
test "compiled dsp runtime param update changes delay length" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(ZERO_SAMPLE)),
    (
      "delay",
      @graph.DspNode::delay(
        input="constant",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=0,
      ),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)
  @debug.assert_eq(output.get(0), ZERO_SAMPLE)
  @debug.assert_eq(output.get(3), ZERO_SAMPLE)

  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "constant",
        @graph.GraphParamSlot::Value0,
        UNIT_SAMPLE,
      ),
    )
    is Ok(_),
  )
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "delay",
        @graph.GraphParamSlot::DelaySamples,
        DELAY_SAMPLES_DOUBLE,
      ),
    )
    is Ok(_),
  )
  compiled.process(context, output)

  @debug.assert_eq(output.get(0), ZERO_SAMPLE)
  @debug.assert_eq(output.get(1), ZERO_SAMPLE)
  @debug.assert_eq(output.get(2), UNIT_SAMPLE)
  @debug.assert_eq(output.get(3), UNIT_SAMPLE)
}

///|
test "compiled dsp reset restores runtime delay parameters" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    (
      "delay",
      @graph.DspNode::delay(
        input="constant",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=0,
      ),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "delay",
        @graph.GraphParamSlot::DelaySamples,
        DELAY_SAMPLES_DOUBLE,
      ),
    )
    is Ok(_),
  )
  compiled.reset_runtime_state()
  compiled.process(context, output)

  @debug.assert_eq(output.get(0), UNIT_SAMPLE)
  @debug.assert_eq(output.get(1), UNIT_SAMPLE)
  @debug.assert_eq(output.get(2), UNIT_SAMPLE)
  @debug.assert_eq(output.get(3), UNIT_SAMPLE)
}

///|
test "compiled dsp applies mixed control batches in order" {
  let context = DspContext(
    sample_rate=SampleRate(ADSR_TEST_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("out", @graph.DspNode::output("mul")),
    ("mul", @graph.DspNode::mul("constant", "env")),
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
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.apply_controls([
      @graph.GraphControl::set_param(
        "constant",
        @graph.GraphParamSlot::Value0,
        HALF_GAIN,
      ),
      @graph.GraphControl::gate_on("env"),
    ])
    is Ok(_),
  )
  compiled.process(context, output)

  @debug.assert_eq(output.get(0), HALF_GAIN)
  @debug.assert_eq(output.get(1), HALF_GAIN * ADSR_SUSTAIN_LEVEL)
  @debug.assert_eq(output.get(2), HALF_GAIN * ADSR_SUSTAIN_LEVEL)
  @debug.assert_eq(output.get(3), HALF_GAIN * ADSR_SUSTAIN_LEVEL)
}

///|
fn enveloped_unit() -> @graph.Dsp raise {
  @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(
      @graph.GraphDocument::of([
        ("out", @graph.DspNode::output("mul")),
        ("mul", @graph.DspNode::mul("constant", "env")),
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
      ]),
    ),
    DspContext(
      sample_rate=SampleRate(ADSR_TEST_SAMPLE_RATE),
      block_size=SMALL_BLOCK_SIZE,
    ),
  ).unwrap()
}

///|
fn rendered(dsp : @graph.Dsp) -> Array[Double] raise {
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  dsp.process(
    DspContext(
      sample_rate=SampleRate(ADSR_TEST_SAMPLE_RATE),
      block_size=SMALL_BLOCK_SIZE,
    ),
    output,
  )
  Array::makei(SMALL_BLOCK_SIZE, i => output.get(i))
}

///|
test "a rejected batch opens no gate" {
  let dsp = enveloped_unit()
  assert_true(
    dsp.apply_controls([
      @graph.GraphControl::gate_on("env"),
      @graph.GraphControl::set_param(
        "constant",
        @graph.GraphParamSlot::Value0,
        0.0 / 0.0,
      ),
    ])
    is Err(_),
  )
  assert_eq(rendered(dsp), [0.0, 0.0, 0.0, 0.0])
}

///|
test "a batch's gates act in the order written" {
  let opened = enveloped_unit()
  assert_true(opened.gate_on("env") is Ok(_))
  let off_then_on = enveloped_unit()
  assert_true(
    off_then_on.apply_controls([
      @graph.GraphControl::gate_off("env"),
      @graph.GraphControl::gate_on("env"),
    ])
    is Ok(_),
  )
  assert_eq(rendered(off_then_on), rendered(opened))
  let closed = enveloped_unit()
  assert_true(closed.gate_on("env") is Ok(_))
  assert_true(closed.gate_off("env") is Ok(_))
  let on_then_off = enveloped_unit()
  assert_true(
    on_then_off.apply_controls([
      @graph.GraphControl::gate_on("env"),
      @graph.GraphControl::gate_off("env"),
    ])
    is Ok(_),
  )
  assert_eq(rendered(on_then_off), rendered(closed))
}

///|
test "validating a batch changes nothing" {
  let validated = enveloped_unit()
  assert_true(
    validated.validate_controls([
      @graph.GraphControl::set_param(
        "constant",
        @graph.GraphParamSlot::Value0,
        0.5,
      ),
      @graph.GraphControl::gate_on("env"),
    ])
    is Ok(_),
  )
  assert_eq(rendered(validated), [0.0, 0.0, 0.0, 0.0])
  let opened = enveloped_unit()
  assert_true(validated.gate_on("env") is Ok(_))
  assert_true(opened.gate_on("env") is Ok(_))
  assert_eq(rendered(validated), rendered(opened))
}

///|
test "compiled dsp rejects invalid control batches without partial updates" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("gain", @graph.DspNode::gain("constant", QUARTER_SAMPLE)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.apply_controls([
      @graph.GraphControl::set_param(
        "gain",
        @graph.GraphParamSlot::Value0,
        HALF_GAIN,
      ),
      @graph.GraphControl::set_param(
        "gain",
        @graph.GraphParamSlot::DelaySamples,
        DELAY_SAMPLES_DOUBLE,
      ),
    ])
    is Err(_),
  )

  compiled.process(context, output)

  @debug.assert_eq(output.get(0), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(1), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(2), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(3), QUARTER_SAMPLE)
}

///|
test "compiled dsp apply_control reports unknown node" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("gain", @graph.DspNode::gain("constant", QUARTER_SAMPLE)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()

  match
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "missing",
        @graph.GraphParamSlot::Value0,
        HALF_GAIN,
      ),
    ) {
    Err(@graph.GraphControlError::UnknownNode("missing")) => ()
    other => fail("expected UnknownNode, got \{@debug.to_string(other)}")
  }
}

///|
test "compiled dsp apply_control reports orphan optimized node" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("unused", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("source", @graph.DspNode::constant(HALF_GAIN)),
    ("out", @graph.DspNode::output("source")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()

  match
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "unused",
        @graph.GraphParamSlot::Value0,
        QUARTER_SAMPLE,
      ),
    ) {
    Err(@graph.GraphControlError::OrphanNode("unused")) => ()
    other => fail("expected OrphanNode, got \{@debug.to_string(other)}")
  }
}

///|
test "compiled dsp apply_control reports invalid slot and value" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    (
      "delay",
      @graph.DspNode::delay(
        input="constant",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=0,
      ),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()

  match
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "constant",
        @graph.GraphParamSlot::DelaySamples,
        1.0,
      ),
    ) {
    Err(
      @graph.GraphControlError::InvalidSlotForNode(
        "constant",
        @graph.DspNodeKind::Constant,
        @graph.GraphParamSlot::DelaySamples,
      ),
    ) => ()
    other => fail("expected InvalidSlotForNode, got \{@debug.to_string(other)}")
  }

  match
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "delay",
        @graph.GraphParamSlot::DelaySamples,
        1.5,
      ),
    ) {
    Err(
      @graph.GraphControlError::InvalidParamValue(
        "delay",
        @graph.DspNodeKind::Delay,
        @graph.GraphParamSlot::DelaySamples,
        1.5,
      ),
    ) => ()
    other => fail("expected InvalidParamValue, got \{@debug.to_string(other)}")
  }
}

///|
test "compiled dsp apply_controls is transactional" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("gain", @graph.DspNode::gain("constant", QUARTER_SAMPLE)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  match
    compiled.apply_controls([
      @graph.GraphControl::set_param(
        "gain",
        @graph.GraphParamSlot::Value0,
        HALF_GAIN,
      ),
      @graph.GraphControl::set_param(
        "gain",
        @graph.GraphParamSlot::DelaySamples,
        DELAY_SAMPLES_DOUBLE,
      ),
    ]) {
    Err(
      @graph.GraphControlError::InvalidSlotForNode(
        "gain",
        @graph.DspNodeKind::Gain,
        @graph.GraphParamSlot::DelaySamples,
      ),
    ) => ()
    other => fail("expected InvalidSlotForNode, got \{@debug.to_string(other)}")
  }

  compiled.process(context, output)

  @debug.assert_eq(output.get(0), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(1), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(2), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(3), QUARTER_SAMPLE)
}

///|
test "compiled stereo dsp apply_control reports invalid gate target" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", 0.0)),
    ("out", @graph.DspNode::stereo_output("pan")),
  ])
  let compiled = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()

  match compiled.apply_control(@graph.GraphControl::gate_on("pan")) {
    Err(
      @graph.GraphControlError::InvalidGateNode("pan", @graph.DspNodeKind::Pan),
    ) => ()
    other => fail("expected InvalidGateNode, got \{@debug.to_string(other)}")
  }
}

///|
test "compiled dsp runtime param update rejects unsupported or invalid values" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    (
      "delay",
      @graph.DspNode::delay(
        input="constant",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=0,
      ),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "constant",
        @graph.GraphParamSlot::DelaySamples,
        DELAY_SAMPLES_DOUBLE,
      ),
    )
    is Err(_),
  )
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "delay",
        @graph.GraphParamSlot::DelaySamples,
        1.5,
      ),
    )
    is Err(_),
  )
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "delay",
        @graph.GraphParamSlot::DelaySamples,
        0.0 / 0.0,
      ),
    )
    is Err(_),
  )
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "delay",
        @graph.GraphParamSlot::Value0,
        INVALID_DELAY_FEEDBACK,
      ),
    )
    is Err(_),
  )
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "delay",
        @graph.GraphParamSlot::Value0,
        CLAMPED_HIGH_DELAY_FEEDBACK,
      ),
    )
    is Err(_),
  )

  compiled.process(context, output)

  @debug.assert_eq(output.get(0), UNIT_SAMPLE)
  @debug.assert_eq(output.get(1), UNIT_SAMPLE)
  @debug.assert_eq(output.get(2), UNIT_SAMPLE)
  @debug.assert_eq(output.get(3), UNIT_SAMPLE)
}

///|
test "prop: a fixed oscillator plays its last finite frequency through every write" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let oscillator = freq_hz => {
    @graph.AnalyzedGraph::analyze(
      @graph.GraphDocument::of([
        ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Saw, freq_hz)),
        ("out", @graph.DspNode::output("osc")),
      ]) catch {
        _ => abort("document")
      },
    )
  }
  let set = freq_hz => {
    @graph.GraphControl::set_param(
      "osc",
      @graph.GraphParamSlot::Value0,
      freq_hz,
    )
  }
  @qc.quick_check_fn(
    fn(input : (UInt64, Array[(UInt32, UInt64, UInt64)])) {
      let (initial_bits, writes) = input
      let initial = any_double(initial_bits)
      let compiled = @graph.Dsp::compile(oscillator(initial), context)
      guard (compiled is Some(_)) == @dsp.is_finite(initial) else {
        return false
      }
      guard compiled is Some(compiled) else { return true }
      let reference = @dsp.Oscillator()
      let mut freq_hz = initial
      let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
      let expected = AudioBuffer::filled(SMALL_BLOCK_SIZE)
      for write in writes {
        let (kind, a, b) = write
        let (first, second) = (any_double(a), any_double(b))
        let (accepted, valid, next) = match kind % 4U {
          0U =>
            (
              compiled.apply_control(set(first)) is Ok(_),
              @dsp.is_finite(first),
              first,
            )
          1U =>
            (
              compiled.set_param("osc", @graph.GraphParamSlot::Value0, first)
              is Ok(_),
              @dsp.is_finite(first),
              first,
            )
          2U =>
            (
              compiled.apply_controls([set(first), set(second)]) is Ok(_),
              @dsp.is_finite(first) && @dsp.is_finite(second),
              second,
            )
          _ => {
            compiled.reset_runtime_state()
            reference.reset()
            (true, true, initial)
          }
        }
        guard accepted == valid else { return false }
        if accepted {
          freq_hz = next
        }
        compiled.process(context, output)
        reference.process_waveform(
          context~,
          output=expected,
          waveform=@dsp.Waveform::Saw,
          step=@dsp.PhaseStep(freq_hz, context.sample_rate()) catch {
            _ => return false
          },
        )
        for index in 0..<SMALL_BLOCK_SIZE {
          guard output.get(index) == expected.get(index) else { return false }
        }
      }
      true
    },
    max_success=500,
  )
}

///|
test "compiled dsp runtime param update rejects invalid biquad values" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=LARGE_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    (
      "filter",
      @graph.DspNode::biquad(
        input="constant",
        mode=BiquadMode::LowPass,
        cutoff_hz=LOWPASS_CUTOFF,
        q=LOWPASS_Q,
      ),
    ),
    ("out", @graph.DspNode::output("filter")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()
  let output = AudioBuffer::filled(LARGE_BLOCK_SIZE)

  compiled.process(context, output)
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "filter",
        @graph.GraphParamSlot::Value0,
        INVALID_NYQUIST_CUTOFF,
      ),
    )
    is Err(_),
  )
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "filter",
        @graph.GraphParamSlot::Value1,
        ZERO_SAMPLE,
      ),
    )
    is Err(_),
  )
  compiled.process(context, output)

  assert_true(output.get(0) > ZERO_SAMPLE)
  assert_true(output.get(0) < UNIT_SAMPLE)
  assert_true(output.any(sample => sample != ZERO_SAMPLE))
}

///|
test "compiled dsp legacy wrappers match apply_control" {
  let context = DspContext(
    sample_rate=SampleRate(ADSR_TEST_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("out", @graph.DspNode::output("mul")),
    ("mul", @graph.DspNode::mul("constant", "env")),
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
  let wrapper_compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()
  let unified_compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()
  let wrapper_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let unified_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(wrapper_compiled.gate_on("env") is Ok(_))
  assert_true(
    unified_compiled.apply_control(@graph.GraphControl::gate_on("env")) is Ok(_),
  )

  wrapper_compiled.process(context, wrapper_output)
  unified_compiled.process(context, unified_output)

  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    @debug.assert_eq(wrapper_output.get(index), unified_output.get(index))
  }

  assert_true(wrapper_compiled.gate_off("env") is Ok(_))
  assert_true(
    unified_compiled.apply_control(@graph.GraphControl::gate_off("env"))
    is Ok(_),
  )

  wrapper_compiled.process(context, wrapper_output)
  unified_compiled.process(context, unified_output)

  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    @debug.assert_eq(wrapper_output.get(index), unified_output.get(index))
  }
}

///|
test "compiled dsp set_param wrapper matches apply_control" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("gain", @graph.DspNode::gain("constant", QUARTER_SAMPLE)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let wrapper_compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()
  let unified_compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()
  let wrapper_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  let unified_output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    wrapper_compiled.set_param("gain", @graph.GraphParamSlot::Value0, HALF_GAIN)
    is Ok(_),
  )
  assert_true(
    unified_compiled.apply_control(
      @graph.GraphControl::set_param(
        "gain",
        @graph.GraphParamSlot::Value0,
        HALF_GAIN,
      ),
    )
    is Ok(_),
  )

  wrapper_compiled.process(context, wrapper_output)
  unified_compiled.process(context, unified_output)

  for index = 0; index < SMALL_BLOCK_SIZE; index = index + 1 {
    @debug.assert_eq(wrapper_output.get(index), unified_output.get(index))
  }
}

///|
test "compiled dsp rejects negative delay_samples via set_param" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    (
      "delay",
      @graph.DspNode::delay(
        input="constant",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=DELAY_SAMPLES,
      ),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()

  // Negative delay_samples must be rejected
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "delay",
        @graph.GraphParamSlot::DelaySamples,
        -1.0,
      ),
    )
    is Err(_),
  )
  // Verify the node still works with the original valid delay_samples
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  compiled.process(context, output)
  @debug.assert_eq(output.get(0), ZERO_SAMPLE)
}

///|
test "compiled dsp rejects delay_samples exceeding delay_max_samples via set_param" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    (
      "delay",
      @graph.DspNode::delay(
        input="constant",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=DELAY_SAMPLES,
      ),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()

  // delay_samples > delay_max_samples (DELAY_CAPACITY=4) must be rejected
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "delay",
        @graph.GraphParamSlot::DelaySamples,
        5.0, // exceeds DELAY_CAPACITY of 4
      ),
    )
    is Err(_),
  )
}

///|
test "compiled dsp accepts valid delay_samples within bounds via set_param" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    (
      "delay",
      @graph.DspNode::delay(
        input="constant",
        max_delay_samples=DELAY_CAPACITY,
        delay_samples=DELAY_SAMPLES,
      ),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(doc),
    context,
  ).unwrap()

  // delay_samples == 0 (lower bound) is valid
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "delay",
        @graph.GraphParamSlot::DelaySamples,
        0.0,
      ),
    )
    is Ok(_),
  )
  // delay_samples == delay_max_samples (upper bound) is valid
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "delay",
        @graph.GraphParamSlot::DelaySamples,
        4.0, // equals DELAY_CAPACITY
      ),
    )
    is Ok(_),
  )
  // delay_samples == 3 (mid-range) is valid
  assert_true(
    compiled.apply_control(
      @graph.GraphControl::set_param(
        "delay",
        @graph.GraphParamSlot::DelaySamples,
        3.0,
      ),
    )
    is Ok(_),
  )
}
