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
    let key = Ctl::Param("gain", @graph.NodeParam::Gain)
    for envelope in [None, Some(1.0), Some(1.0000001192092896)] {
      let make_patch : (Double) -> @graph.Patch[Ctl] raise @graph.PatchError = amount => {
        @graph.Patch::build(p => {
          let input = p.constant(1.5)
          match envelope {
            None => input.gain(p.bind(key, default=amount))
            Some(env_val) =>
              input.shaped_by(
                p.constant(env_val),
                level=p.bind(key, default=amount),
              )
          }
        })
      }
      let compiled = @graph.PatchRuntime(make_patch(midpoint), ctx) catch {
        _ => return false
      }
      let input : Float = 1.5 * Float::from_double(envelope.unwrap_or(1.0))
      for amount in [midpoint, -midpoint] {
        compiled.process()
        guard compiled.output().left()[0] == input * Float::from_double(amount) else {
          return false
        }
        for invalid in [sign * boundary, sign * 1.0e40, sign / 0.0, 0.0 / 0.0] {
          let rejected = try make_patch(invalid) catch {
            InvalidParamValue(param=Gain, ..) => true
            _ => false
          } noraise {
            _ => false
          }
          guard rejected && compiled.set(key, invalid) is InvalidParamValue else {
            return false
          }
          compiled.process()
          guard compiled.output().left()[0] ==
            input * Float::from_double(amount) else {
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
  let patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
    p
    .constant(UNIT_SAMPLE)
    .gain(p.bind(Ctl::Param("gain", Gain), default=QUARTER_SAMPLE))
  })
  let compiled = @graph.PatchRuntime(patch, context)
  let output = compiled.output().left()
  // A slot of a template binding more keys than this graph's.
  let foreign_patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
    p
    .constant(UNIT_SAMPLE)
    .gain(p.bind(Ctl::Param("gain", Gain), default=QUARTER_SAMPLE))
    .gain(p.bind(Ctl::Param("more", Gain), default=UNIT_SAMPLE))
  })
  let foreign = foreign_patch.control(
    Ctl::Param("more", @graph.NodeParam::Gain),
  )
  let batch = @graph.ControlBatch(capacity=2)
  batch
  ..set(
    compiled.control(Ctl::Param("gain", @graph.NodeParam::Gain)).unwrap(),
    HALF_GAIN,
  )
  .set(foreign.unwrap(), DELAY_TIME)

  match compiled.apply(batch) {
    UnknownHandle => ()
    other => fail("expected UnknownHandle, got \{@debug.to_string(other)}")
  }

  compiled.process()

  @debug.assert_eq(output[0], Float::from_double(QUARTER_SAMPLE))
  @debug.assert_eq(output[1], Float::from_double(QUARTER_SAMPLE))
  @debug.assert_eq(output[2], Float::from_double(QUARTER_SAMPLE))
  @debug.assert_eq(output[3], Float::from_double(QUARTER_SAMPLE))
}

///|
test "prop: an oscillator plays its last finite frequency through every write" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  let oscillator = (freq_hz : Double) => {
    let patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
      let freq = p.param(Ctl::Param("osc", Value), default=freq_hz)
      p.oscillator(freq, waveform=@dsp.Waveform::Saw)
    }) catch {
      _ => return None
    }
    try @graph.PatchRuntime(patch, context) catch {
      _ => None
    } noraise {
      dsp => Some(dsp)
    }
  }
  let set = freq_hz => (Ctl::Param("osc", @graph.NodeParam::Value), freq_hz)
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
      let output = compiled.output().left()
      let expected = AudioBuffer::filled(SMALL_BLOCK_SIZE)
      for write in writes {
        let (kind, a, b) = write
        let (first, second) = (any_double(a), any_double(b))
        let (accepted, valid, next) = match kind % 4U {
          0U =>
            (
              compiled.apply(
                staged(
                  key => compiled.control(key),
                  key => compiled.gate_control(key),
                  [set(first)],
                ),
              )
              is Applied,
              @dsp.is_finite(first),
              first,
            )
          1U =>
            (
              compiled.set(Ctl::Param("osc", @graph.NodeParam::Value), first)
              is Applied,
              @dsp.is_finite(first),
              first,
            )
          2U =>
            (
              compiled.apply(
                staged(
                  key => compiled.control(key),
                  key => compiled.gate_control(key),
                  [set(first), set(second)],
                ),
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
        compiled.process()
        let step_opt : @dsp.PhaseStep? = try
          @dsp.PhaseStep::from_hz(freq_hz, context.sample_rate())
        catch {
          _ => None
        } noraise {
          s => Some(s)
        }
        match step_opt {
          Some(step) => {
            reference.process_waveform(
              output=expected.mut_view(),
              waveform=@dsp.Waveform::Saw,
              step~,
            )
            for index in 0..<SMALL_BLOCK_SIZE {
              guard output[index] == expected[index] else { return false }
            }
          }
          None => ()
        }
      }
      true
    },
    max_success=300,
  )
}

///|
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
    Gate(_) => true
  }
  (ctl, value, valid)
}

///|
fn batch_matches_sets(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let stereo = gen.next(2) == 0
  let patch : @graph.Patch[Ctl] = if stereo {
    @graph.Patch::build_stereo(p => {
      let level = p.param(Ctl::Param("level", Value), default=0.5)
      let gate = p.gate(Ctl::Gate("env"))
      let env = p.adsr(
        gate~,
        attack=0.002,
        decay=0.002,
        sustain=p.bind(Ctl::Param("env", Sustain), default=0.5),
        release=0.003,
      )
      (level * env).pan(p.bind(Ctl::Param("pan", Position)))
    })
  } else {
    @graph.Patch::build(p => {
      let level = p.param(Ctl::Param("level", Value), default=0.5)
      let gate = p.gate(Ctl::Gate("env"))
      let env = p.adsr(
        gate~,
        attack=0.002,
        decay=0.002,
        sustain=p.bind(Ctl::Param("env", Sustain), default=0.5),
        release=0.003,
      )
      level * env
    })
  }
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let dsp = @graph.PatchRuntime(patch, ctx, channels=rig_channels(stereo))
  let batched = dsp_rig(dsp, ctx)
  let check_all = (writes : Array[(Ctl, Double)]) => {
    dsp.check(
      staged(key => dsp.control(key), key => dsp.gate_control(key), writes),
    )
  }
  let sequential = dsp_rig(
    @graph.PatchRuntime(patch, ctx, channels=rig_channels(stereo)),
    ctx,
  )
  for _ in 0..<(1 + gen.next(6)) {
    let writes = Array::makei(1 + gen.next(4), _ => batch_write(gen, stereo))
    let batch = writes.map(write => (write.0, write.1))
    let valid = writes.all(write => write.2)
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
fn filtered_unit(stereo : Bool) -> @graph.PatchRuntime[Ctl] raise {
  let patch : @graph.Patch[Ctl] = if stereo {
    @graph.Patch::build(p => {
      p
      .constant(UNIT_SAMPLE)
      .pan(0.5)
      .lowpass(
        cutoff_hz=p.bind(Ctl::Param("filter", Cutoff), default=LOWPASS_CUTOFF),
        q=p.bind(Ctl::Param("filter", Q), default=LOWPASS_Q),
      )
      .mixdown()
    })
  } else {
    @graph.Patch::build(p => {
      p
      .constant(UNIT_SAMPLE)
      .lowpass(
        cutoff_hz=p.bind(Ctl::Param("filter", Cutoff), default=LOWPASS_CUTOFF),
        q=p.bind(Ctl::Param("filter", Q), default=LOWPASS_Q),
      )
    })
  }
  @graph.PatchRuntime(
    patch,
    DspContext(
      sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
      block_size=LARGE_BLOCK_SIZE,
    ),
  )
}

///|
fn filtered_block(dsp : @graph.PatchRuntime[Ctl]) -> Array[Double] {
  dsp.process()
  Array::makei(LARGE_BLOCK_SIZE, i => dsp.output().left()[i].to_double())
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
              played.set(Ctl::Param("filter", @graph.NodeParam::Cutoff), value),
            )
          1U =>
            ignore(played.set(Ctl::Param("filter", @graph.NodeParam::Q), value))
          _ => ignore(filtered_block(played))
        }
      }
      played.reset()
      filtered_block(played) == filtered_block(fresh) &&
      filtered_block(played) == filtered_block(fresh)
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
      let patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
        let gate = p.gate(Ctl::Gate("env"))
        p.adsr(gate~, attack~, decay~, sustain~, release~)
      }) catch {
        _ => return false
      }
      let graph = @graph.PatchRuntime(patch, context) catch {
        _ => return false
      }
      let model = @dsp.Adsr(
        attack=@dsp.StageTime::seconds(attack, rate),
        decay=@dsp.StageTime::seconds(decay, rate),
        sustain=@dsp.SustainLevel(sustain),
        release=@dsp.StageTime::seconds(release, rate),
      ) catch {
        _ => return false
      }
      let output = graph.output().left()
      for op in ops {
        match op % 3U {
          0U => {
            guard graph.set_gate(Ctl::Gate("env"), true) is Applied else {
              return false
            }
            model.gate_on()
          }
          1U => {
            guard graph.set_gate(Ctl::Gate("env"), false) is Applied else {
              return false
            }
            model.gate_off()
          }
          _ => {
            graph.process()
            for index in 0..<SMALL_BLOCK_SIZE {
              guard output[index] == model.tick() else { return false }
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
  let value = Ctl::Param("constant", @graph.NodeParam::Value)
  let amount = Ctl::Param("gain", @graph.NodeParam::Gain)
  let patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
    p
    .param(value, default=UNIT_SAMPLE)
    .gain(p.bind(amount, default=QUARTER_SAMPLE))
  })
  let dsp = @graph.PatchRuntime(patch, context)
  let nan = 0.0 / 0.0
  let batch = @graph.ControlBatch(capacity=2)
  batch
  ..set(dsp.control(value).unwrap(), HALF_GAIN)
  .set(dsp.control(amount).unwrap(), nan)
  assert_true(dsp.apply(batch) is InvalidParamValue)
  @debug.assert_eq(dsp.refused_entry(), Some(1))
  assert_true(dsp.set(amount, nan) is InvalidParamValue)
  @debug.assert_eq(dsp.refused_entry(), None)
  assert_true(dsp.check(batch) is InvalidParamValue)
  @debug.assert_eq(dsp.refused_entry(), Some(1))
  let overflowed = @graph.ControlBatch(capacity=1)
  assert_false(overflowed.is_full())
  assert_false(overflowed.is_overflowed())
  overflowed.set(dsp.control(value).unwrap(), HALF_GAIN)
  assert_true(overflowed.is_full())
  assert_false(overflowed.is_overflowed())
  overflowed.set(dsp.control(value).unwrap(), HALF_GAIN)
  assert_true(overflowed.is_overflowed())
  assert_true(dsp.restart(overflowed) is CapacityExceeded)
  @debug.assert_eq(dsp.refused_entry(), None)
  overflowed.clear()
  assert_false(overflowed.is_overflowed())
}

///|
test "a control batch of negative capacity is refused" {
  let refused = try @graph.ControlBatch::ControlBatch(capacity=-1) catch {
    error => Some(error)
  } noraise {
    (_ : @graph.ControlBatch[Ctl]) => None
  }
  @debug.assert_eq(
    refused,
    Some(@graph.ControlBatchError::NegativeCapacity(-1)),
  )
  let empty : @graph.ControlBatch[Ctl] = @graph.ControlBatch::ControlBatch(
    capacity=0,
  )
  @debug.assert_eq(empty.length(), 0)
}
