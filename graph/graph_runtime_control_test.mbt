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
  let compiled = @graph.Dsp::compile(controlled(doc), context)
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)
  @debug.assert_eq(output.get(0), 1.5)

  assert_true(
    compiled.set(Ctl::Param("gain", @graph.GraphParam::Amount), 2.0) is None,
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
  let compiled = @graph.Dsp::compile(controlled(doc), context)
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)
  @debug.assert_eq(output.get(0), 3.0)

  assert_true(
    compiled.set(Ctl::Param("clip", @graph.GraphParam::Threshold), 7.0) is None,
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
      @graph.DspNode::delay(input="constant", max_delay=MAX_DELAY, delay=0.0),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(controlled(doc), context)
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  compiled.process(context, output)
  @debug.assert_eq(output.get(0), ZERO_SAMPLE)
  @debug.assert_eq(output.get(3), ZERO_SAMPLE)

  assert_true(
    compiled.set(Ctl::Param("constant", @graph.GraphParam::Value), UNIT_SAMPLE)
    is None,
  )
  assert_true(
    compiled.set(Ctl::Param("delay", @graph.GraphParam::DelayTime), DELAY_TIME)
    is None,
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
      @graph.DspNode::delay(input="constant", max_delay=MAX_DELAY, delay=0.0),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(controlled(doc), context)
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.set(Ctl::Param("delay", @graph.GraphParam::DelayTime), DELAY_TIME)
    is None,
  )
  compiled.reset_runtime_state()
  compiled.process(context, output)

  @debug.assert_eq(output.get(0), UNIT_SAMPLE)
  @debug.assert_eq(output.get(1), UNIT_SAMPLE)
  @debug.assert_eq(output.get(2), UNIT_SAMPLE)
  @debug.assert_eq(output.get(3), UNIT_SAMPLE)
}

///|
/// A filter on a constant, through a stereo pan and back to mono when
/// `stereo`.
fn filtered_unit(stereo : Bool) -> @graph.Dsp[Ctl] raise {
  let filter = (input : String) => {
    @graph.DspNode::biquad(
      input~,
      mode=BiquadMode::LowPass,
      cutoff_hz=LOWPASS_CUTOFF,
      q=LOWPASS_Q,
    )
  }
  let nodes = if stereo {
    [
      ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
      ("pan", @graph.DspNode::pan("constant", 0.5)),
      ("filter", filter("pan")),
      ("mono", @graph.DspNode::stereo_mixdown("filter")),
      ("out", @graph.DspNode::output("mono")),
    ]
  } else {
    [
      ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
      ("filter", filter("constant")),
      ("out", @graph.DspNode::output("filter")),
    ]
  }
  @graph.Dsp::compile(
    controlled(@graph.GraphDocument::of(nodes)),
    DspContext(
      sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
      block_size=LARGE_BLOCK_SIZE,
    ),
  )
}

///|
fn filtered_block(dsp : @graph.Dsp[Ctl]) -> Array[Double] raise {
  let output = AudioBuffer::filled(LARGE_BLOCK_SIZE)
  dsp.process(
    DspContext(
      sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
      block_size=LARGE_BLOCK_SIZE,
    ),
    output,
  )
  Array::makei(LARGE_BLOCK_SIZE, i => output.get(i))
}

///|
test "prop: a reset filter graph plays as a fresh compile after any writes" {
  @qc.quick_check_fn(
    (input : (Bool, Array[(UInt32, UInt64)])) => {
      let (stereo, writes) = input
      let fresh = filtered_unit(stereo) catch { _ => return false }
      let played = filtered_unit(stereo) catch { _ => return false }
      for write in writes {
        let (kind, bits) = write
        let value = any_double(bits)
        match kind % 3U {
          0U =>
            ignore(
              played.set(Ctl::Param("filter", @graph.GraphParam::Cutoff), value),
            )
          1U =>
            ignore(
              played.set(Ctl::Param("filter", @graph.GraphParam::Q), value),
            )
          _ => ignore(filtered_block(played) catch { _ => return false })
        }
      }
      played.reset_runtime_state()
      try
        filtered_block(played) == filtered_block(fresh) &&
        filtered_block(played) == filtered_block(fresh)
      catch {
        _ => false
      }
    },
    max_success=300,
  )
}

///|
test "prop: a graph envelope plays as a dsp envelope given the same gates" {
  @qc.quick_check_fn(
    (input : ((UInt32, UInt32), (UInt32, UInt32), Array[UInt32])) => {
      let ((attack_bits, decay_bits), (sustain_bits, release_bits), ops) = input
      let rate = @dsp.SampleRate(ADSR_TEST_SAMPLE_RATE) catch {
        _ => return false
      }
      let context = DspContext(sample_rate=rate, block_size=SMALL_BLOCK_SIZE) catch {
        _ => return false
      }
      let seconds = (bits : UInt32) => (bits % 20U).to_double() / rate.hz()
      let (attack, decay, release) = (
        seconds(attack_bits),
        seconds(decay_bits),
        seconds(release_bits),
      )
      let sustain = (sustain_bits % 101U).to_double() / 100.0
      let graph = @graph.Dsp::compile(
        controlled(
          @graph.GraphDocument::of([
            ("out", @graph.DspNode::output("env")),
            ("env", @graph.DspNode::adsr(attack~, decay~, sustain~, release~)),
          ]),
        ),
        context,
      ) catch {
        _ => return false
      }
      let model = @dsp.Adsr(
        attack=@dsp.StageLength(attack, rate),
        decay=@dsp.StageLength(decay, rate),
        sustain=@dsp.SustainLevel(sustain),
        release=@dsp.StageLength(release, rate),
      ) catch {
        _ => return false
      }
      let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
      for op in ops {
        match op % 3U {
          0U => {
            guard graph.set(Ctl::Gate("env"), 1.0) is None else { return false }
            model.gate_on()
          }
          1U => {
            guard graph.set(Ctl::Gate("env"), 0.0) is None else { return false }
            model.gate_off()
          }
          _ => {
            graph.process(context, output)
            for index in 0..<SMALL_BLOCK_SIZE {
              guard output.get(index) == model.tick() else { return false }
            }
          }
        }
      }
      true
    },
    max_success=300,
  )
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
        attack=ADSR_ATTACK,
        decay=ADSR_DECAY,
        sustain=ADSR_SUSTAIN_LEVEL,
        release=ADSR_RELEASE,
      ),
    ),
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
  ])
  let compiled = @graph.Dsp::compile(controlled(doc), context)
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.set_all(
      staged(key => compiled.slot(key), [
        (Ctl::Param("constant", @graph.GraphParam::Value), HALF_GAIN),
        (Ctl::Gate("env"), 1.0),
      ]),
    )
    is None,
  )
  compiled.process(context, output)

  @debug.assert_eq(output.get(0), HALF_GAIN)
  @debug.assert_eq(output.get(1), HALF_GAIN * ADSR_SUSTAIN_LEVEL)
  @debug.assert_eq(output.get(2), HALF_GAIN * ADSR_SUSTAIN_LEVEL)
  @debug.assert_eq(output.get(3), HALF_GAIN * ADSR_SUSTAIN_LEVEL)
}

///|
fn enveloped_unit() -> @graph.Dsp[Ctl] raise {
  @graph.Dsp::compile(
    controlled(
      @graph.GraphDocument::of([
        ("out", @graph.DspNode::output("mul")),
        ("mul", @graph.DspNode::mul("constant", "env")),
        (
          "env",
          @graph.DspNode::adsr(
            attack=ADSR_ATTACK,
            decay=ADSR_DECAY,
            sustain=ADSR_SUSTAIN_LEVEL,
            release=ADSR_RELEASE,
          ),
        ),
        ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
      ]),
    ),
    DspContext(
      sample_rate=SampleRate(ADSR_TEST_SAMPLE_RATE),
      block_size=SMALL_BLOCK_SIZE,
    ),
  )
}

///|
fn rendered(dsp : @graph.Dsp[Ctl]) -> Array[Double] raise {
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
    dsp.set_all(
      staged(key => dsp.slot(key), [
        (Ctl::Gate("env"), 1.0),
        (Ctl::Param("constant", @graph.GraphParam::Value), 0.0 / 0.0),
      ]),
    )
    is Some(_),
  )
  assert_eq(rendered(dsp), [0.0, 0.0, 0.0, 0.0])
}

///|
test "a batch's gates act in the order written" {
  let opened = enveloped_unit()
  assert_true(opened.set(Ctl::Gate("env"), 1.0) is None)
  let off_then_on = enveloped_unit()
  assert_true(
    off_then_on.set_all(
      staged(key => off_then_on.slot(key), [
        (Ctl::Gate("env"), 0.0),
        (Ctl::Gate("env"), 1.0),
      ]),
    )
    is None,
  )
  assert_eq(rendered(off_then_on), rendered(opened))
  let closed = enveloped_unit()
  assert_true(closed.set(Ctl::Gate("env"), 1.0) is None)
  assert_true(closed.set(Ctl::Gate("env"), 0.0) is None)
  let on_then_off = enveloped_unit()
  assert_true(
    on_then_off.set_all(
      staged(key => on_then_off.slot(key), [
        (Ctl::Gate("env"), 1.0),
        (Ctl::Gate("env"), 0.0),
      ]),
    )
    is None,
  )
  assert_eq(rendered(on_then_off), rendered(closed))
}

///|
test "validating a batch changes nothing" {
  let validated = enveloped_unit()
  assert_true(
    validated.check_all(
      staged(key => validated.slot(key), [
        (Ctl::Param("constant", @graph.GraphParam::Value), 0.5),
        (Ctl::Gate("env"), 1.0),
      ]),
    )
    is None,
  )
  assert_eq(rendered(validated), [0.0, 0.0, 0.0, 0.0])
  let opened = enveloped_unit()
  assert_true(validated.set(Ctl::Gate("env"), 1.0) is None)
  assert_true(opened.set(Ctl::Gate("env"), 1.0) is None)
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
  let compiled = @graph.Dsp::compile(controlled(doc), context)
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.set_all(
      staged(key => compiled.slot(key), [
        (Ctl::Param("gain", @graph.GraphParam::Amount), HALF_GAIN),
        (Ctl::Param("gain", @graph.GraphParam::Amount), 0.0 / 0.0),
      ]),
    )
    is Some(_),
  )

  compiled.process(context, output)

  @debug.assert_eq(output.get(0), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(1), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(2), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(3), QUARTER_SAMPLE)
}

///|
test "compiled dsp set reports an unknown key" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("gain", @graph.DspNode::gain("constant", QUARTER_SAMPLE)),
    ("out", @graph.DspNode::output("gain")),
  ])
  let compiled = @graph.Dsp::compile(controlled(doc), context)

  assert_true(
    compiled.set(Ctl::Param("missing", @graph.GraphParam::Amount), HALF_GAIN)
    is Some(UnknownKey),
  )
  match compiled.last_rejection() {
    Some(UnknownKey(Ctl::Param("missing", Amount))) => ()
    other => fail("expected UnknownKey, got \{@debug.to_string(other)}")
  }
}

///|
test "compiled dsp set reports an invalid value" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    (
      "delay",
      @graph.DspNode::delay(input="constant", max_delay=MAX_DELAY, delay=0.0),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(controlled(doc), context)

  assert_true(
    compiled.set(Ctl::Param("delay", @graph.GraphParam::DelayTime), 1.5)
    is Some(InvalidParamValue),
  )
  match compiled.last_rejection() {
    Some(
      InvalidParamValue(
        Ctl::Param("delay", DelayTime),
        "delay",
        @graph.GraphParam::DelayTime,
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
  let compiled = @graph.Dsp::compile(controlled(doc), context)
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  // A slot of a template binding more keys than this graph's.
  let foreign = controlled(
    @graph.GraphDocument::of([
      ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
      ("gain", @graph.DspNode::gain("constant", QUARTER_SAMPLE)),
      ("more", @graph.DspNode::gain("gain", UNIT_SAMPLE)),
      ("out", @graph.DspNode::output("more")),
    ]),
  ).slot(Ctl::Param("more", @graph.GraphParam::Amount))
  let batch = @graph.ControlBatch(2)
  batch.push(
    compiled.slot(Ctl::Param("gain", @graph.GraphParam::Amount)).unwrap(),
    HALF_GAIN,
  )
  batch.push(foreign.unwrap(), DELAY_TIME)

  match compiled.set_all(batch) {
    Some(UnknownSlot(_)) => ()
    other => fail("expected UnknownSlot, got \{@debug.to_string(other)}")
  }

  compiled.process(context, output)

  @debug.assert_eq(output.get(0), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(1), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(2), QUARTER_SAMPLE)
  @debug.assert_eq(output.get(3), QUARTER_SAMPLE)
}

///|
test "a gate bound to a node that is not an envelope is rejected" {
  let doc = @graph.GraphDocument::of([
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
    ("pan", @graph.DspNode::pan("constant", 0.0)),
    ("out", @graph.DspNode::output("pan")),
  ])
  try
    @graph.BoundTemplate::of(@graph.AnalyzedGraph::analyze(doc), [
      @graph.ControlBinding::gate(key="gate", node="pan"),
    ])
  catch {
    InvalidGateNode(0, "pan") => ()
    _ => fail("expected InvalidGateNode")
  } noraise {
    _ => fail("expected InvalidGateNode")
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
      @graph.DspNode::delay(input="constant", max_delay=MAX_DELAY, delay=0.0),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(controlled(doc), context)
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)

  assert_true(
    compiled.set(
      Ctl::Param("constant", @graph.GraphParam::DelayTime),
      DELAY_TIME,
    )
    is Some(_),
  )
  assert_true(
    compiled.set(Ctl::Param("delay", @graph.GraphParam::DelayTime), 1.5)
    is Some(_),
  )
  assert_true(
    compiled.set(Ctl::Param("delay", @graph.GraphParam::DelayTime), 0.0 / 0.0)
    is Some(_),
  )
  assert_true(
    compiled.set(
      Ctl::Param("delay", @graph.GraphParam::Feedback),
      INVALID_DELAY_FEEDBACK,
    )
    is Some(_),
  )
  assert_true(
    compiled.set(
      Ctl::Param("delay", @graph.GraphParam::Feedback),
      CLAMPED_HIGH_DELAY_FEEDBACK,
    )
    is Some(_),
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
    let document = @graph.GraphDocument::of([
      ("osc", @graph.DspNode::oscillator(@dsp.Waveform::Saw, freq_hz)),
      ("out", @graph.DspNode::output("osc")),
    ]) catch {
      _ => return None
    }
    let template = controlled(document) catch { _ => return None }
    try @graph.Dsp::compile(template, context) catch {
      _ => None
    } noraise {
      dsp => Some(dsp)
    }
  }
  let set = freq_hz => {
    (Ctl::Param("osc", @graph.GraphParam::Frequency), freq_hz)
  }
  @qc.quick_check_fn(
    fn(input : (UInt64, Array[(UInt32, UInt64, UInt64)])) {
      let (initial_bits, writes) = input
      let initial = any_double(initial_bits)
      let compiled = oscillator(initial)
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
              compiled.set_all(staged(key => compiled.slot(key), [set(first)]))
              is None,
              @dsp.is_finite(first),
              first,
            )
          1U =>
            (
              compiled.set(
                Ctl::Param("osc", @graph.GraphParam::Frequency),
                first,
              )
              is None,
              @dsp.is_finite(first),
              first,
            )
          2U =>
            (
              compiled.set_all(
                staged(key => compiled.slot(key), [set(first), set(second)]),
              )
              is None,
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
  let compiled = @graph.Dsp::compile(controlled(doc), context)
  let output = AudioBuffer::filled(LARGE_BLOCK_SIZE)

  compiled.process(context, output)
  assert_true(
    compiled.set(
      Ctl::Param("filter", @graph.GraphParam::Cutoff),
      INVALID_NYQUIST_CUTOFF,
    )
    is Some(_),
  )
  assert_true(
    compiled.set(Ctl::Param("filter", @graph.GraphParam::Q), ZERO_SAMPLE)
    is Some(_),
  )
  compiled.process(context, output)

  assert_true(output.get(0) > ZERO_SAMPLE)
  assert_true(output.get(0) < UNIT_SAMPLE)
  assert_true(output.any(sample => sample != ZERO_SAMPLE))
}

///|
test "compiled dsp rejects a negative delay time via set_param" {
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
        max_delay=MAX_DELAY,
        delay=DELAY_TIME,
      ),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(controlled(doc), context)

  // A negative delay time must be rejected
  assert_true(
    compiled.set(
      Ctl::Param("delay", @graph.GraphParam::DelayTime),
      -1.0 / STANDARD_SAMPLE_RATE,
    )
    is Some(_),
  )
  // Verify the node still works with the original valid delay time
  let output = AudioBuffer::filled(SMALL_BLOCK_SIZE)
  compiled.process(context, output)
  @debug.assert_eq(output.get(0), ZERO_SAMPLE)
}

///|
test "compiled dsp rejects a delay time exceeding max delay via set_param" {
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
        max_delay=MAX_DELAY,
        delay=DELAY_TIME,
      ),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(controlled(doc), context)

  // A delay time above MAX_DELAY must be rejected
  assert_true(
    compiled.set(
      Ctl::Param("delay", @graph.GraphParam::DelayTime),
      5.0 / STANDARD_SAMPLE_RATE,
    )
    is Some(_),
  )
}

///|
test "compiled dsp accepts a valid delay time within bounds via set_param" {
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
        max_delay=MAX_DELAY,
        delay=DELAY_TIME,
      ),
    ),
    ("out", @graph.DspNode::output("delay")),
  ])
  let compiled = @graph.Dsp::compile(controlled(doc), context)

  // A delay time of 0 (lower bound) is valid
  assert_true(
    compiled.set(Ctl::Param("delay", @graph.GraphParam::DelayTime), 0.0) is None,
  )
  // A delay time equal to the max delay (upper bound) is valid
  assert_true(
    compiled.set(Ctl::Param("delay", @graph.GraphParam::DelayTime), MAX_DELAY)
    is None,
  )
  // A mid-range delay time is valid
  assert_true(
    compiled.set(
      Ctl::Param("delay", @graph.GraphParam::DelayTime),
      3.0 / STANDARD_SAMPLE_RATE,
    )
    is None,
  )
}
