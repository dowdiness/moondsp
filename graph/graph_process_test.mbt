///|
test "compiled dsp renders an oscillator gain clip chain" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=LARGE_BLOCK_SIZE,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    p
    .oscillator(p.constant(OSCILLATOR_FREQ), waveform=Sine)
    .gain(HALF_GAIN)
    .clip(CLIP_THRESHOLD)
  })
  let compiled = @graph.PatchRuntime(patch, context)
  let output = compiled.output().left()

  compiled.process()

  @debug.assert_eq(output[0], ZERO_SAMPLE)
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
      let patch : @graph.Patch[Unit] = try! @graph.Patch::build(p => {
        let big_sig = p.constant(big)
        let small_sig = p.constant(small)
        let cancel_sig = p.constant(-big)
        let src = if live { big_sig.gain(1.0) } else { big_sig }
        src + small_sig + cancel_sig
      })
      let graph = try! @graph.PatchRuntime(patch, context)
      graph.process()
      graph.output().left()[0]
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
        @dsp.AudioBuffer::filled(1, init=Float::from_double(small)).view(),
      )
      signal.mix_from(
        @dsp.AudioBuffer::filled(1, init=Float::from_double(last)).view(),
      )
      let render = (live : Bool) => {
        let patch : @graph.Patch[Unit] = try! @graph.Patch::build(p => {
          let small_sig = if live {
            p.oscillator(p.constant(440.0), waveform=Square).gain(small)
          } else {
            p.constant(small)
          }
          p.constant(authored) + small_sig + p.constant(last)
        })
        let graph = try! @graph.PatchRuntime(patch, context)
        graph.process()
        graph.output().left()[0]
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
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    p.noise(seed=NOISE_SEED)
  })
  let compiled = @graph.PatchRuntime(patch, context)
  let output = compiled.output().left()

  compiled.process()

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
  let patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
    let gate = p.gate(Ctl::Gate("env"))
    let env = p.adsr(
      gate~,
      attack=ADSR_ATTACK,
      decay=ADSR_DECAY,
      sustain=ADSR_SUSTAIN_LEVEL,
      release=ADSR_RELEASE,
    )
    env * p.constant(UNIT_SAMPLE)
  })
  let compiled = @graph.PatchRuntime(patch, context)
  let output = compiled.output().left()

  assert_true(compiled.set_gate(Ctl::Gate("env"), true) is Applied)
  compiled.process()

  @debug.assert_eq(output[0], Float::from_double(UNIT_SAMPLE))
  @debug.assert_eq(output[1], Float::from_double(ADSR_SUSTAIN_LEVEL))
  @debug.assert_eq(output[2], Float::from_double(ADSR_SUSTAIN_LEVEL))
  @debug.assert_eq(output[3], Float::from_double(ADSR_SUSTAIN_LEVEL))

  assert_true(compiled.set_gate(Ctl::Gate("env"), false) is Applied)
  compiled.process()

  @debug.assert_eq(output[0], 0.125)
  @debug.assert_eq(output[1], ZERO_SAMPLE)
  @debug.assert_eq(output[2], ZERO_SAMPLE)
  @debug.assert_eq(output[3], ZERO_SAMPLE)
}

///|
test "compiled dsp applies low-pass biquad in graph" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=LARGE_BLOCK_SIZE,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    p.constant(UNIT_SAMPLE).lowpass(cutoff_hz=LOWPASS_CUTOFF, q=LOWPASS_Q)
  })
  let compiled = @graph.PatchRuntime(patch, context)
  let output = compiled.output().left()

  compiled.process()

  assert_true(output[0] > ZERO_SAMPLE)
  assert_true(output[0] < Float::from_double(UNIT_SAMPLE))
  assert_true(output[1] > output[0])
  assert_true(output[2] > output[1])
  assert_true(output[7] < Float::from_double(UNIT_SAMPLE))
}

///|
fn block_then_zeros_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let stereo = gen.next(2) == 0
  let graph_seed = gen.next(1 << 30)
  let patch = match (stereo, gen.next(2) == 0) {
    (false, false) => gen_mono_graph(graph_seed)
    (false, true) => gen_mono_feedback_graph(graph_seed)
    (true, false) => gen_stereo_graph(graph_seed)
    (true, true) => gen_stereo_feedback_graph(graph_seed)
  }
  let ctx = channels_context()
  let capacity = ctx.block_size()
  let longer_size = capacity + 1 + gen.next(capacity)
  let dsp = @graph.PatchRuntime(patch, ctx)
  let twin = @graph.PatchRuntime(patch, ctx)
  let left = dsp.output().left()
  let right = dsp.output().right()
  for index in 0..<6 {
    let size = match gen.next(4) {
      _ if index == 0 => capacity
      0 => longer_size
      _ => gen.next(capacity + 1)
    }
    let ok = dsp.process_frames(size)
    guard ok == (size > 0 && size <= capacity) else { return false }
    for i in 0..<capacity {
      let (want_left, want_right) = if i < size && size <= capacity {
        guard twin.process_frames(1) else { return false }
        (twin.output().left()[0], twin.output().right()[0])
      } else {
        (0.0, 0.0)
      }
      guard (left[i] - want_left).abs() <= 0.000000001 * (1.0 + want_left.abs()) &&
        (right[i] - want_right).abs() <= 0.000000001 * (1.0 + want_right.abs()) else {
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
    filter.configure(
      LowPass,
      @dsp.CutoffFrequency::assume_valid_hz(12000.0, rate),
      @dsp.QFactor::assume_valid(q),
    )
    let buffer = @dsp.AudioBuffer::filled(1)
    let patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
      p
      .param(Ctl::Param("x", Value), default=0.0)
      .lowpass(cutoff_hz=12000.0, q~)
    }) catch {
      _ => return false
    }
    let dsp = @graph.PatchRuntime(patch, ctx) catch { _ => return false }
    let mut first : Float = 0.0
    for i, x in [loud, loud, 0.0, loud] {
      buffer.set(0, x)
      filter.process_in_place(buffer.mut_view())
      guard dsp.set(Ctl::Param("x", Value), x.to_double()) is Applied else {
        return false
      }
      dsp.process()
      let sample = buffer.get(0)
      guard (match i {
        1 =>
          sample.to_double().is_inf() &&
          dsp.output().left()[0] == 0.0 &&
          dsp.last_sanitized_count() > 0
        2 =>
          sample == 0.0 &&
          dsp.output().left()[0] == 0.0 &&
          dsp.last_sanitized_count() == 0
        0 => {
          first = sample
          sample.to_double() * sign > 0.0 && dsp.output().left()[0] == sample
        }
        _ => sample == first && dsp.output().left()[0] == first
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
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    p.oscillator(p.constant(OSCILLATOR_FREQ), waveform=Sine)
  })
  let compiled = @graph.PatchRuntime(patch, context)
  let output = compiled.output().left()

  compiled.process()

  @debug.assert_eq(output[0], ZERO_SAMPLE)
  assert_true(output.any(sample => sample != ZERO_SAMPLE))
}

///|
test "compiled dsp: FM oscillator with modulated frequency" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=LARGE_BLOCK_SIZE,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    let mod_sig = p.oscillator(p.constant(2.0), waveform=Sine).gain(100.0)
    let freq = mod_sig + p.constant(300.0)
    p.oscillator(freq, waveform=Sine)
  })
  let compiled = @graph.PatchRuntime(patch, context)
  let output = compiled.output().left()

  compiled.process()

  assert_true(output.any(sample => sample != ZERO_SAMPLE))
}

///|
test "compiled dsp: StereoSignal Add and Sub operate channel-wise" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  // Hard-left (-1.0) puts full level on left and 0 on right; hard-right (1.0) puts 0 on left and full level on right.
  let sum_patch : @graph.Patch[Unit] = @graph.Patch::build_stereo(p => {
    let left_only = p.constant(0.25).pan(-1.0)
    let right_only = p.constant(0.5).pan(1.0)
    left_only + right_only
  })
  let sum_rt = @graph.PatchRuntime(sum_patch, context)
  sum_rt.process()
  for i in 0..<SMALL_BLOCK_SIZE {
    assert_true((sum_rt.output().left()[i] - (0.25 : Float)).abs() < 1.0e-5)
    assert_true((sum_rt.output().right()[i] - (0.5 : Float)).abs() < 1.0e-5)
  }

  let diff_patch : @graph.Patch[Unit] = @graph.Patch::build_stereo(p => {
    let a = p.constant(0.5).pan(-1.0) + p.constant(0.25).pan(1.0)
    let b = p.constant(0.25).pan(-1.0) + p.constant(0.75).pan(1.0)
    a - b
  })
  let diff_rt = @graph.PatchRuntime(diff_patch, context)
  diff_rt.process()
  for i in 0..<SMALL_BLOCK_SIZE {
    assert_true((diff_rt.output().left()[i] - (0.25 : Float)).abs() < 1.0e-5)
    assert_true((diff_rt.output().right()[i] - (-0.5 : Float)).abs() < 1.0e-5)
  }
}

///|
test "compiled dsp: StereoSignal Add rejects cross-builder operands" {
  let mut leaked : @graph.StereoSignal[Unit]? = None
  let _ : @graph.Patch[Unit] = @graph.Patch::build_stereo(p => {
    let s = p.constant(1.0).pan(0.0)
    leaked = Some(s)
    s
  })
  let foreign = leaked.unwrap()
  let result : Result[@graph.Patch[Unit], @graph.PatchError] = Ok(
    @graph.Patch::build_stereo(p => p.constant(0.5).pan(0.0) + foreign),
  ) catch {
    e => Err(e)
  }
  assert_true(result is Err(CrossBuilderSignal))
}
