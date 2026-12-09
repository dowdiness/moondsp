///|
test "prop: both gain forms prepare a finite binary32 amount before multiplying" {
  let ctx = channels_context()
  @qc.quick_check_fn(fn(seed : Int32) {
    let gen = ChannelsGen(seed)
    let sign = if gen.next(2) == 0 { -1.0 } else { 1.0 }
    let midpoint = sign *
      (1.0 + (2 * gen.next(32) + 1).to_double() / 16777216.0)
    let max = Float::reinterpret_from_int(0x7f7fffff).to_double()
    let ulp = max - Float::reinterpret_from_int(0x7f7ffffe).to_double()
    let boundary = max + ulp / 2.0
    let large = sign * (max + ulp / 4.0)
    for envelope in [None, Some(1.0), Some(1.0000001192092896)] {
      let doc = amount => {
        @graph.GraphDocument::of([
          ("in", @graph.DspNode::constant(1.5)),
          ("env", @graph.DspNode::constant(envelope.unwrap_or(1.0))),
          (
            "gain",
            match envelope {
              None => @graph.DspNode::gain("in", amount)
              Some(_) =>
                @graph.DspNode::envelope_gain(
                  input="in",
                  envelope="env",
                  amount~,
                )
            },
          ),
          ("out", @graph.DspNode::output("gain")),
        ])
      }
      let key = Ctl::Param("gain", @graph.GraphParam::Amount)
      let compiled = @graph.AudioPatch::compile(controlled(doc(midpoint)), ctx) catch {
        _ => return false
      }
      let input : Float = 1.5 * Float::from_double(envelope.unwrap_or(1.0))
      for amount in [midpoint, -midpoint] {
        compiled.process(ctx)
        guard compiled.left().get(0) == input * Float::from_double(amount) else {
          return false
        }
        for invalid in [sign * boundary, sign * 1.0e40, sign / 0.0, 0.0 / 0.0] {
          let rejected = try doc(invalid) catch {
            InvalidParamValue("gain", Amount, _) => true
            _ => false
          } noraise {
            _ => false
          }
          guard rejected && compiled.set(key, invalid) is InvalidParamValue else {
            return false
          }
          compiled.process(ctx)
          guard compiled.left().get(0) == input * Float::from_double(amount) else {
            return false
          }
        }
        guard compiled.set(key, -amount) is Applied else { return false }
      }
      guard compiled.set(key, large) is Applied else { return false }
    }
    true
  })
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
  let compiled = @graph.AudioPatch::compile(controlled(doc), context)
  let output = compiled.left()
  // A slot of a template binding more keys than this graph's.
  let foreign = controlled(
    @graph.GraphDocument::of([
      ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
      ("gain", @graph.DspNode::gain("constant", QUARTER_SAMPLE)),
      ("more", @graph.DspNode::gain("gain", UNIT_SAMPLE)),
      ("out", @graph.DspNode::output("more")),
    ]),
  ).slot(Ctl::Param("more", @graph.GraphParam::Amount))
  let batch = @graph.ControlUpdate(2)
  batch.set(
    compiled.slot(Ctl::Param("gain", @graph.GraphParam::Amount)).unwrap(),
    HALF_GAIN,
  )
  batch.set(foreign.unwrap(), DELAY_TIME)

  match compiled.apply(batch) {
    UnknownSlot => ()
    other => fail("expected UnknownSlot, got \{@debug.to_string(other)}")
  }

  compiled.process(context)

  @debug.assert_eq(output.get(0), Float::from_double(QUARTER_SAMPLE))
  @debug.assert_eq(output.get(1), Float::from_double(QUARTER_SAMPLE))
  @debug.assert_eq(output.get(2), Float::from_double(QUARTER_SAMPLE))
  @debug.assert_eq(output.get(3), Float::from_double(QUARTER_SAMPLE))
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
    try @graph.AudioPatch::compile(template, context) catch {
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
      let output = compiled.left()
      let expected = AudioBuffer::filled(SMALL_BLOCK_SIZE)
      for write in writes {
        let (kind, a, b) = write
        let (first, second) = (any_double(a), any_double(b))
        let (accepted, valid, next) = match kind % 4U {
          0U =>
            (
              compiled.apply(staged(key => compiled.slot(key), [set(first)]))
              is Applied,
              @dsp.is_finite(first),
              first,
            )
          1U =>
            (
              compiled.set(
                Ctl::Param("osc", @graph.GraphParam::Frequency),
                first,
              )
              is Applied,
              @dsp.is_finite(first),
              first,
            )
          2U =>
            (
              compiled.apply(
                staged(key => compiled.slot(key), [set(first), set(second)]),
              )
              is Applied,
              @dsp.is_finite(first) && @dsp.is_finite(second),
              second,
            )
          _ => {
            compiled.reset()
            reference.reset()
            (true, true, initial)
          }
        }
        guard accepted == valid else { return false }
        if accepted {
          freq_hz = next
        }
        compiled.process(context)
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
/// A random write to the enveloped graph: a parameter or the gate, valid or
/// not, and whether the graph takes it.
fn batch_write(gen : ChannelsGen, stereo : Bool) -> (Ctl, Double, Bool) {
  let (ctl, value) : (Ctl, Double) = match
    gen.next(if stereo { 4 } else { 3 }) {
    0 =>
      (
        Param("level", Value),
        if gen.next(5) == 0 {
          0.0 / 0.0
        } else {
          gen.between(-2.0, 2.0)
        },
      )
    1 => (Gate("env"), [0.0, 1.0, 0.5][gen.next(3)])
    2 => (Param("env", Sustain), gen.between(-0.25, 1.25))
    _ => (Param("pan", Position), gen.between(-1.0, 1.0))
  }
  let valid = match ctl {
    Param(_, param) => in_domain(param, value, false, 0.0)
    Gate(_) => value == 0.0 || value == 1.0
  }
  (ctl, value, valid)
}

///|
/// A batch sounds as its writes set one by one in order when the graph takes
/// every write, and changes nothing otherwise; checking a batch changes
/// nothing.
fn batch_matches_sets(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let stereo = gen.next(2) == 0
  let entries = [
    ("level", @graph.DspNode::constant(0.5)),
    (
      "env",
      @graph.DspNode::adsr(
        attack=0.002,
        decay=0.002,
        sustain=0.5,
        release=0.003,
      ),
    ),
    ("voice", @graph.DspNode::mul("level", "env")),
  ]
  if stereo {
    entries.push(("pan", @graph.DspNode::pan("voice", 0.0)))
  }
  entries.push(
    ("out", @graph.DspNode::output(if stereo { "pan" } else { "voice" })),
  )
  let document = @graph.GraphDocument::of(entries)
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let dsp = @graph.AudioPatch::compile(
    controlled(document),
    ctx,
    channels=rig_channels(stereo),
  )
  let batched = dsp_rig(dsp, ctx)
  let check_all = (writes : Array[(Ctl, Double)]) => {
    dsp.check(staged(key => dsp.slot(key), writes))
  }
  let sequential = graph_rig(document, stereo, ctx)
  for _ in 0..<(1 + gen.next(6)) {
    let writes = Array::makei(1 + gen.next(4), _ => batch_write(gen, stereo))
    let batch = writes.map(write => (write.0, write.1))
    let valid = writes.all(write => write.2)
    // Check it, set it, or check and then set it.
    let mode = gen.next(3)
    guard mode == 1 || (check_all(batch) is Applied) == valid else {
      return false
    }
    if mode != 0 {
      guard ((batched.set_all)(batch) is Applied) == valid else { return false }
      if valid {
        for write in writes {
          guard (sequential.set)(write.0, write.1) is Applied else {
            return false
          }
        }
      }
    }
    guard (batched.block)() == (sequential.block)() else { return false }
  }
  true
}

///|
test "prop: a batch sounds as its writes set in order, or changes nothing" {
  @qc.quick_check_fn(
    seed => batch_matches_sets(seed) catch { _ => false },
    max_success=300,
  )
}

///|
/// A filter on a constant, through a stereo pan and back to mono when
/// `stereo`.
fn filtered_unit(stereo : Bool) -> @graph.AudioPatch[Ctl] raise {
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
  @graph.AudioPatch::compile(
    controlled(@graph.GraphDocument::of(nodes)),
    DspContext(
      sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
      block_size=LARGE_BLOCK_SIZE,
    ),
  )
}

///|
fn filtered_block(dsp : @graph.AudioPatch[Ctl]) -> Array[Double] raise {
  dsp.process(
    DspContext(
      sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
      block_size=LARGE_BLOCK_SIZE,
    ),
  )
  Array::makei(LARGE_BLOCK_SIZE, i => dsp.left().get(i).to_double())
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
      played.reset()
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
      let graph = @graph.AudioPatch::compile(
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
        attack=@dsp.StageTime(attack, rate),
        decay=@dsp.StageTime(decay, rate),
        sustain=@dsp.SustainLevel(sustain),
        release=@dsp.StageTime(release, rate),
      ) catch {
        _ => return false
      }
      let output = graph.left()
      for op in ops {
        match op % 3U {
          0U => {
            guard graph.set(Ctl::Gate("env"), 1.0) is Applied else {
              return false
            }
            model.gate_on()
          }
          1U => {
            guard graph.set(Ctl::Gate("env"), 0.0) is Applied else {
              return false
            }
            model.gate_off()
          }
          _ => {
            graph.process(context)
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
test "refused_entry is the refused write's batch index, and None for a single write or an overflow" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let dsp = @graph.AudioPatch::compile(
    controlled(
      @graph.GraphDocument::of([
        ("constant", @graph.DspNode::constant(UNIT_SAMPLE)),
        ("gain", @graph.DspNode::gain("constant", QUARTER_SAMPLE)),
        ("out", @graph.DspNode::output("gain")),
      ]),
    ),
    context,
  )
  let value = Ctl::Param("constant", @graph.GraphParam::Value)
  let amount = Ctl::Param("gain", @graph.GraphParam::Amount)
  let nan = 0.0 / 0.0
  let batch = @graph.ControlUpdate(2)
  batch.set(dsp.slot(value).unwrap(), HALF_GAIN)
  batch.set(dsp.slot(amount).unwrap(), nan)
  assert_true(dsp.apply(batch) is InvalidParamValue)
  @debug.assert_eq(dsp.refused_entry(), Some(1))
  assert_true(dsp.set(amount, nan) is InvalidParamValue)
  @debug.assert_eq(dsp.refused_entry(), None)
  assert_true(dsp.check(batch) is InvalidParamValue)
  @debug.assert_eq(dsp.refused_entry(), Some(1))
  let overflowed = @graph.ControlUpdate(1)
  overflowed.set(dsp.slot(value).unwrap(), HALF_GAIN)
  overflowed.set(dsp.slot(value).unwrap(), HALF_GAIN)
  assert_true(dsp.restart(overflowed) is CapacityExceeded)
  @debug.assert_eq(dsp.refused_entry(), None)
}

///|
test "a control batch of negative capacity is refused" {
  let refused = try @graph.ControlUpdate::ControlUpdate(-1) catch {
    error => Some(error)
  } noraise {
    (_ : @graph.ControlUpdate[Ctl]) => None
  }
  @debug.assert_eq(
    refused,
    Some(@graph.ControlUpdateError::NegativeCapacity(-1)),
  )
  let empty : @graph.ControlUpdate[Ctl] = @graph.ControlUpdate::ControlUpdate(0)
  @debug.assert_eq(empty.length(), 0)
}
