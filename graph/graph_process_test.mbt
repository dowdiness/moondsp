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
  let compiled = @graph.AudioPatch::compile(controlled(document), context)
  let output = compiled.left()

  compiled.process(context)

  @debug.assert_eq(output.get(0), ZERO_SAMPLE)
  assert_true(output.any(sample => sample != ZERO_SAMPLE))
  assert_true(
    output.all(sample => {
      sample >= -Float::from_double(CLIP_THRESHOLD) &&
      sample <= Float::from_double(CLIP_THRESHOLD)
    }),
  )
}

///|
test "property: folded and live mixes round at the same signal boundaries" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=1,
  )
  @qc.quick_check_fn_error((input : (UInt32, UInt32, UInt32)) => {
    let (a, b, c) = input
    // Adding one near 2^24 is a halfway case in binary32; near 2^53 it
    // already is one in binary64. Vary parity, sign and side of the tie.
    let base = if a % 2 == 0 { 16777216.0 } else { 9007199254740992.0 }
    let sign = if b % 2 == 0 { 1.0 } else { -1.0 }
    let big = sign * (base + 2.0 * (a / 2 % 16).to_double())
    let small = sign * [0.75, 1.0, 1.25][(c % 3).reinterpret_as_int()]
    let render = (live : Bool) => {
      let input = if live { "live" } else { "big" }
      let doc = @graph.GraphDocument::of([
        ("big", @graph.DspNode::constant(big)),
        ("small", @graph.DspNode::constant(small)),
        ("cancel", @graph.DspNode::constant(-big)),
        ("live", @graph.DspNode::gain("big", 1.0)),
        ("sum", @graph.DspNode::mix(input, "small")),
        ("residue", @graph.DspNode::mix("sum", "cancel")),
        ("out", @graph.DspNode::output("residue")),
      ])
      let graph = try! @graph.AudioPatch::compile(controlled(doc), context)
      graph.process(context)
      graph.left().get(0)
    }
    assert_eq(render(false), render(true))
  })
}

///|
test "property: static, folded and live two-stage Mix round each sum to binary32" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=1,
  )
  @qc.quick_check_fn_error((bits : (UInt32, UInt32, Bool)) => {
    let (index, side, negative) = bits
    let bin = (index % 1024U).reinterpret_as_int()
    let sign = if negative { -1.0 } else { 1.0 }
    let big = sign * (16777216.0 + 2.0 * bin.to_double())
    let authored = big + 0.25 * sign
    let small = sign * [0.75, 1.0, 1.25][(side % 3U).reinterpret_as_int()]
    let step = if small.abs() > 1.0 || (small.abs() == 1.0 && bin % 2 == 1) {
      1
    } else {
      0
    }
    for cancel in [true, false] {
      let last = if cancel { -big } else { sign }
      let expected = Float::from_double(
        if cancel {
          sign * 2.0 * step.to_double()
        } else {
          let middle = bin + step
          sign * (16777216.0 + 2.0 * (middle + middle % 2).to_double())
        },
      )
      let signal = @dsp.AudioBuffer::filled(
        1,
        init=Float::from_double(authored),
      )
      signal.mix_from(
        context,
        @dsp.AudioBuffer::filled(1, init=Float::from_double(small)),
      )
      signal.mix_from(
        context,
        @dsp.AudioBuffer::filled(1, init=Float::from_double(last)),
      )
      let render = (live : Bool) => {
        let nodes = if live {
          [
            ("osc", @graph.DspNode::oscillator(Square, 440.0)),
            ("small", @graph.DspNode::gain("osc", small)),
          ]
        } else {
          [("small", @graph.DspNode::constant(small))]
        }
        nodes.push(("big", @graph.DspNode::constant(authored)))
        nodes.push(("last", @graph.DspNode::constant(last)))
        nodes.push(("sum", @graph.DspNode::mix("big", "small")))
        nodes.push(("result", @graph.DspNode::mix("sum", "last")))
        nodes.push(("out", @graph.DspNode::output("result")))
        let graph = try! @graph.AudioPatch::compile(
          unbound(
            @graph.AnalyzedGraph::analyze(@graph.GraphDocument::of(nodes)),
          ),
          context,
        )
        graph.process(context)
        graph.left().get(0)
      }
      assert_eq(
        (signal.get(0), render(false), render(true)),
        (expected, expected, expected),
      )
    }
  })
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
  let compiled = @graph.AudioPatch::compile(controlled(document), context)
  let output = compiled.left()

  compiled.process(context)

  assert_true(output.any(sample => sample != ZERO_SAMPLE))
  assert_true(
    output.all(sample => {
      sample >= -Float::from_double(UNIT_SAMPLE) &&
      sample <= Float::from_double(UNIT_SAMPLE)
    }),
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
        attack=ADSR_ATTACK,
        decay=ADSR_DECAY,
        sustain=ADSR_SUSTAIN_LEVEL,
        release=ADSR_RELEASE,
      ),
    ),
    ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
  ])
  let compiled = @graph.AudioPatch::compile(controlled(document), context)
  let output = compiled.left()

  assert_true(compiled.set(Ctl::Gate("env"), 1.0) is Applied)
  compiled.process(context)

  @debug.assert_eq(output.get(0), Float::from_double(UNIT_SAMPLE))
  @debug.assert_eq(output.get(1), Float::from_double(ADSR_SUSTAIN_LEVEL))
  @debug.assert_eq(output.get(2), Float::from_double(ADSR_SUSTAIN_LEVEL))
  @debug.assert_eq(output.get(3), Float::from_double(ADSR_SUSTAIN_LEVEL))

  assert_true(compiled.set(Ctl::Gate("env"), 0.0) is Applied)
  compiled.process(context)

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
  let compiled = @graph.AudioPatch::compile(controlled(document), context)
  let output = compiled.left()

  compiled.process(context)

  assert_true(output.get(0) > ZERO_SAMPLE)
  assert_true(output.get(0) < Float::from_double(UNIT_SAMPLE))
  assert_true(output.get(1) > output.get(0))
  assert_true(output.get(2) > output.get(1))
  assert_true(output.get(7) < Float::from_double(UNIT_SAMPLE))
}

///|
/// After a block of any size, whatever block came before, `left` and
/// `right` hold the samples a twin rendering one sample at a time gives,
/// then zeros; a block longer than the compiled block size is all zeros and
/// advances nothing.
fn block_then_zeros_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let stereo = gen.next(2) == 0
  let graph_seed = gen.next(1 << 30)
  let document = match (stereo, gen.next(2) == 0) {
    (false, false) => gen_mono_graph(graph_seed)
    (false, true) => gen_mono_feedback_graph(graph_seed)
    (true, false) => gen_stereo_graph(graph_seed)
    (true, true) => gen_stereo_feedback_graph(graph_seed)
  }
  let ctx = channels_context()
  let capacity = ctx.block_size()
  let blocks = ctx.shorter_blocks()
  let longer = DspContext(
    sample_rate=ctx.sample_rate(),
    block_size=capacity + 1 + gen.next(capacity),
  )
  let template = unbound(@graph.AnalyzedGraph::analyze(document))
  let dsp = @graph.AudioPatch::compile(template, ctx)
  let twin = @graph.AudioPatch::compile(template, ctx)
  let left = dsp.left()
  let right = dsp.right()
  for index in 0..<6 {
    let size = match gen.next(4) {
      _ if index == 0 => capacity
      0 => longer.block_size()
      _ => gen.next(capacity + 1)
    }
    dsp.process(if size > capacity { longer } else { blocks[size] })
    for i in 0..<capacity {
      let (want_left, want_right) = if i < size && size <= capacity {
        twin.process(blocks[1])
        (twin.left().get(0), twin.right().get(0))
      } else {
        (0.0, 0.0)
      }
      guard (left.get(i) - want_left).abs() <=
        0.000000001 * (1.0 + want_left.abs()) &&
        (right.get(i) - want_right).abs() <=
        0.000000001 * (1.0 + want_right.abs()) else {
        return false
      }
    }
  }
  true
}

///|
test "prop: a block renders its samples then zeros, and a block past the compiled size renders silence" {
  @qc.quick_check_fn(
    seed => block_then_zeros_holds(seed) catch { _ => false },
    max_success=200,
  )
}

///|
test "prop: a Float filter overflow clears history at both signal boundaries" {
  let rate = @dsp.SampleRate(48000.0)
  let ctx = DspContext(sample_rate=rate, block_size=1)
  @qc.quick_check_fn(fn(seed : Int32) {
    let gen = ChannelsGen(seed)
    let sign = if gen.next(2) == 0 { -1.0 } else { 1.0 }
    let loud = Float::from_double(sign * gen.between(2.9e38, 3.3e38))
    let q = gen.between(8.0, 16.0)
    let filter = @dsp.Biquad()
    filter.update(
      LowPass,
      @dsp.CutoffFrequency::or_abort(12000.0, rate),
      @dsp.QFactor::or_abort(q),
    )
    let buffer = @dsp.AudioBuffer::filled(1)
    let doc = @graph.GraphDocument::of([
      ("x", @graph.DspNode::constant(0.0)),
      (
        "filter",
        @graph.DspNode::biquad(input="x", mode=LowPass, cutoff_hz=12000.0, q~),
      ),
      ("out", @graph.DspNode::output("filter")),
    ]) catch {
      _ => return false
    }
    let dsp = @graph.AudioPatch::compile(controlled(doc), ctx) catch {
      _ => return false
    }
    let mut first : Float = 0.0
    for i, x in [loud, loud, 0.0, loud] {
      buffer.set(0, x)
      filter.process(ctx, buffer)
      guard dsp.set(Ctl::Param("x", Value), x.to_double()) is Applied else {
        return false
      }
      dsp.process(ctx)
      let sample = buffer.get(0)
      guard (match i {
        1 =>
          sample.to_double().is_inf() &&
          dsp.left().get(0) == 0.0 &&
          dsp.last_sanitized_count() > 0
        2 =>
          sample == 0.0 &&
          dsp.left().get(0) == 0.0 &&
          dsp.last_sanitized_count() == 0
        0 => {
          first = sample
          sample.to_double() * sign > 0.0 && dsp.left().get(0) == sample
        }
        _ => sample == first && dsp.left().get(0) == first
      }) else {
        return false
      }
    }
    true
  })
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
  let compiled = @graph.AudioPatch::compile(controlled(document), context)
  let output = compiled.left()

  compiled.process(context)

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
  let compiled = @graph.AudioPatch::compile(controlled(document), context)
  let output = compiled.left()

  compiled.process(context)

  assert_true(output.any(sample => sample != ZERO_SAMPLE))
}
