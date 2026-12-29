///|
test "Patch::build wires signals with + / * / - and compiles to audio" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    let a = p.constant(0.5)
    let b = p.constant(0.25)
    let c = p.constant(0.1)
    (a + b - c) * p.constant(0.5)
  })
  let audio = @graph.PatchRuntime(patch, context)
  audio.process()
  // ((0.5 + 0.25) - 0.1) * 0.5 = 0.325
  assert_true(
    audio.output().left.all(sample => (sample - 0.325).abs() < 0.0001),
  )
}

///|
test "Patch::build supports param, gate, and ControlStatus" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let synth : @graph.Patch[String] = @graph.Patch::build(p => {
    let freq = p.param("freq", default=220.0)
    let gate = p.gate("gate")
    let osc = p.saw(freq)
    let env = p.adsr(gate~, attack=0.001, decay=0.05, sustain=0.8, release=0.05)
    (osc * env)
    .lowpass(cutoff_hz=p.bind("cutoff", default=1200.0), q=1.0)
    .gain(p.bind("level", default=0.25))
  })

  let audio = @graph.PatchRuntime(synth, context)
  let cutoff = synth.control("cutoff").unwrap()
  let gate = synth.gate_control("gate").unwrap()
  let level = synth.control("level").unwrap()

  let batch : @graph.ControlBatch[String] = @graph.ControlBatch(capacity=4)
  batch..set(cutoff, 3500.0)..set(level, 0.4).gate_on(gate)
  assert_false(batch.is_overflowed())
  assert_true(audio.apply(batch) is Applied)
  assert_true(audio.apply(batch).is_applied())

  audio.process()
  assert_true(audio.output().left.any(sample => sample != 0.0))

  // Invalid value returns flat ControlStatus::InvalidParamValue
  batch..clear().set(cutoff, 0.0 / 0.0)
  assert_true(audio.apply(batch) is InvalidParamValue)
  assert_true(
    audio.last_rejection()
    is Some(InvalidParamValue(key="cutoff", param=Value, entry=Some(0), ..)),
  )
}

///|
test "Patch::build supports multi-target scaled bindings (ADR-0038)" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    let freq = p.param("note", default=440.0, unit=MidiToHz)
    let osc1 = p.saw(freq)
    let osc2 = p.saw(freq.gain(1.01))
    (osc1 + osc2).gain(0.2)
  })
  let audio = @graph.PatchRuntime(patch, context)
  let note = patch.control("note").unwrap()
  let batch : @graph.ControlBatch[String] = @graph.ControlBatch(capacity=2)
  batch.set(note, 60.0)
  assert_true(audio.apply(batch) is Applied)
  audio.process()
  assert_true(audio.output().left.any(sample => sample != 0.0))
}

///|
test "Signal::range maps bipolar signal cleanly" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    // 1.0 in [-1, 1] maps to hi (800.0)
    p.constant(1.0).map_bipolar(min=200.0, max=800.0)
  })
  let audio = @graph.PatchRuntime(patch, context)
  audio.process()
  assert_true(audio.output().left.all(sample => (sample - 800.0).abs() < 0.01))
}

///|
test "Signal::remap rejects degenerate or non-finite ranges instead of falling back" {
  let zero_span : Result[@graph.Patch[Unit], @graph.PatchError] = Ok(
    @graph.Patch::build(p => {
      p.constant(0.5).remap(from_min=1.0, from_max=1.0, to_min=0.0, to_max=10.0)
    }),
  ) catch {
    err => Err(err)
  }
  assert_true(zero_span is Err(InvalidRemapRange))

  let nan_range : Result[@graph.Patch[Unit], @graph.PatchError] = Ok(
    @graph.Patch::build(p => {
      p
      .constant(0.5)
      .remap(from_min=0.0 / 0.0, from_max=1.0, to_min=0.0, to_max=10.0)
    }),
  ) catch {
    err => Err(err)
  }
  assert_true(nan_range is Err(InvalidRemapRange))
}

///|
test "Patch::build rejects signals mixed across different PatchBuilders" {
  let mut leaked : @graph.Signal[Unit]? = None
  let _ : @graph.Patch[Unit] = @graph.Patch::build(p => {
    let s = p.constant(0.5)
    leaked = Some(s)
    s
  })
  let foreign = leaked.unwrap()

  // Mixing via `+`
  let add_res : Result[@graph.Patch[Unit], @graph.PatchError] = Ok(
    @graph.Patch::build(p => p.constant(0.25) + foreign),
  ) catch {
    err => Err(err)
  }
  assert_true(add_res is Err(CrossBuilderSignal))

  // Returning a foreign signal directly
  let ret_res : Result[@graph.Patch[Unit], @graph.PatchError] = Ok(
    @graph.Patch::build(_p => foreign),
  ) catch {
    err => Err(err)
  }
  assert_true(ret_res is Err(CrossBuilderSignal))

  // Passing a foreign signal to oscillator
  let osc_res : Result[@graph.Patch[Unit], @graph.PatchError] = Ok(
    @graph.Patch::build(p => p.oscillator(foreign, waveform=Sine)),
  ) catch {
    err => Err(err)
  }
  assert_true(osc_res is Err(CrossBuilderSignal))
}

///|
test "ControlStatus covers gate, param, and capacity errors" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    let gate = p.gate("gate")
    let env = p.adsr(gate~, attack=0.001, decay=0.05, sustain=0.5, release=0.05)
    p
    .saw(p.constant(220.0))
    .lowpass(cutoff_hz=p.bind("cutoff", default=1000.0), q=0.707) *
    env
  })
  let audio = @graph.PatchRuntime(patch, context)
  let gate = patch.gate_control("gate").unwrap()
  let cutoff = patch.control("cutoff").unwrap()

  // Typed handles prevent cross-kind lookup
  assert_true(patch.control("gate") is None)
  assert_true(patch.gate_control("cutoff") is None)

  // InvalidParamValue (cutoff not a number)
  let batch : @graph.ControlBatch[String] = @graph.ControlBatch(capacity=1)
  batch.set(cutoff, 0.0 / 0.0)
  assert_true(audio.apply(batch) is InvalidParamValue)

  // CapacityExceeded (batch capacity is 1, staging 2 entries poisons the batch)
  batch..clear()..gate_on(gate).set(cutoff, 1200.0)
  assert_true(batch.is_overflowed())
  assert_true(audio.apply(batch) is CapacityExceeded)

  // gate_off applies cleanly after clear lifts the poison
  batch..clear().gate_off(gate)
  assert_false(batch.is_overflowed())
  assert_true(audio.apply(batch) is Applied)
}

///|
test "PatchRuntime custom constructor compiles Patch directly" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.param("v", default=0.4)
  })
  let audio = @graph.PatchRuntime(patch, context)
  audio.process()
  assert_true(audio.output().left.all(sample => (sample - 0.4).abs() < 0.0001))
  assert_true(audio.set("v", 0.9) is Applied)
  audio.process()
  assert_true(audio.output().left.all(sample => (sample - 0.9).abs() < 0.0001))
}

///|
test "PatchRuntime crossfade swap preserves control handles across Patch::build patches" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.param("val", default=0.5)
  })
  let live = @graph.PatchRuntime(patch, context)
  let val = live.control("val").unwrap()
  live.process()
  assert_true(live.output().left.all(sample => (sample - 0.5).abs() < 0.0001))

  assert_true(live.set_handle(val, 0.75) is Applied)
  live.process()
  assert_true(live.output().left.all(sample => (sample - 0.75).abs() < 0.0001))

  let next_patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.param("val", default=0.8)
  })
  live.swap(next_patch, crossfade_samples=4)
  live.process()
  live.process()
  assert_true(live.output().left.all(sample => (sample - 0.8).abs() < 0.0001))
}

///|
test "Signal::map_unit, remap, shaped_by, and sine compose self-explanatorily" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let unit_patch : @graph.Patch[Unit] = @graph.Patch::build(patch => {
    // 0.5 in [0, 1] maps to 150.0 in [60, 240]
    patch.constant(0.5).map_unit(min=60.0, max=240.0)
  })
  let unit_audio = @graph.PatchRuntime(unit_patch, context)
  unit_audio.process()
  assert_true(
    unit_audio.output().left.all(sample => (sample - 150.0).abs() < 0.01),
  )

  let remap_patch : @graph.Patch[Unit] = @graph.Patch::build(patch => {
    // 2.0 in [0, 4] maps to 50.0 in [0, 100]
    patch
    .constant(2.0)
    .remap(from_min=0.0, from_max=4.0, to_min=0.0, to_max=100.0)
  })
  let remap_audio = @graph.PatchRuntime(remap_patch, context)
  remap_audio.process()
  assert_true(
    remap_audio.output().left.all(sample => (sample - 50.0).abs() < 0.01),
  )

  let kick : @graph.Patch[String] = @graph.Patch::build(patch => {
    let gate = patch.gate("gate")
    let pitch_env = patch.adsr(
      gate~,
      attack=0.0005,
      decay=0.04,
      sustain=0.0,
      release=0.04,
    )
    let amp_env = patch.adsr(
      gate~,
      attack=0.0005,
      decay=0.1,
      sustain=0.0,
      release=0.05,
    )
    let pitch_hz = pitch_env.map_unit(min=60.0, max=240.0)
    patch.sine(pitch_hz).shaped_by(amp_env, level=0.8)
  })
  let kick_audio = @graph.PatchRuntime(kick, context)
  let gate = kick.gate_control("gate").unwrap()
  let batch : @graph.ControlBatch[String] = @graph.ControlBatch(capacity=1)
  batch.gate_on(gate)
  assert_true(kick_audio.apply(batch) is Applied)
  kick_audio.process()
  assert_true(kick_audio.output().left.any(sample => sample != 0.0))
}

///|
test "PatchBuilder::param is never constant-folded and updates oscillator at control rate" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=16,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(b => {
    let freq = b.param("freq", default=220.0)
    b.sine(freq.gain(2.0))
  })
  let audio = @graph.PatchRuntime(patch, context)
  audio.process()
  let at_440 = audio.output().left.to_owned()

  // Compare with fixed 440 Hz oscillator
  let ref_patch : @graph.Patch[Unit] = @graph.Patch::build(b => {
    b.sine(b.constant(440.0))
  })
  let ref_audio = @graph.PatchRuntime(ref_patch, context)
  ref_audio.process()
  @debug.assert_eq(at_440, ref_audio.output().left.to_owned())

  // Update param to 440.0 -> oscillator now runs at 880.0 Hz
  assert_true(audio.set("freq", 440.0) is Applied)
  audio.process()
  assert_true(audio.output().left.any(sample => sample != 0.0))
}

///|
test "Patch rejects mixing gate and param bindings on the same key" {
  let result : Result[@graph.Patch[String], @graph.PatchError] = Ok(
    @graph.Patch::build(p => {
      let gate = p.gate("shared")
      let env = p.adsr(
        gate~,
        attack=0.01,
        decay=0.05,
        sustain=0.5,
        release=0.05,
      )
      let freq = p.param("shared", default=440.0)
      p.sine(freq) * env
    }),
  ) catch {
    e => Err(e)
  }
  assert_true(result is Err(MixedGateAndParamBinding(binding=1)))
}

///|
test "Patch::build_stereo wires StereoSignal processors and compiles as Stereo" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=32,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build_stereo(b => {
    let freq = b.param("freq", default=440.0)
    b
    .sine(freq)
    .pan(b.bind("pan", default=0.8))
    .lowpass(cutoff_hz=b.bind("cutoff", default=4000.0))
    .delay(max_delay_s=0.05, delay_s=0.0, feedback=0.0)
    .gain(0.9)
    .clip(0.95)
  })
  let audio = @graph.PatchRuntime(patch, context)
  @debug.assert_eq(audio.channels(), @graph.Channels::Stereo)
  audio.process()
  let mut right_peak : Float = 0.0
  let mut left_peak : Float = 0.0
  for i in 0..<32 {
    let l = audio.output().left[i].abs()
    let r = audio.output().right[i].abs()
    if l > left_peak {
      left_peak = l
    }
    if r > right_peak {
      right_peak = r
    }
  }
  assert_true(right_peak > left_peak)
  assert_true(audio.set("pan", -0.8) is Applied)
  audio.process()
  audio.process()
  let mut left_after : Float = 0.0
  let mut right_after : Float = 0.0
  for i in 0..<32 {
    let l = audio.output().left[i].abs()
    let r = audio.output().right[i].abs()
    if l > left_after {
      left_after = l
    }
    if r > right_after {
      right_after = r
    }
  }
  assert_true(left_after > right_after)
}

///|
test "StereoSignal::mixdown returns a mono Signal usable in Patch::build" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=16,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build(b => {
    (-b.sine(b.constant(440.0)).pan(-0.6).lowpass(cutoff_hz=2000.0, q=0.707)).mixdown()
  })
  let audio = @graph.PatchRuntime(patch, context)
  @debug.assert_eq(audio.channels(), @graph.Channels::Mono)
  audio.process()
  assert_true(audio.output().left.any(s => s != 0.0))
  for i in 0..<16 {
    assert_eq(audio.output().left[i], audio.output().right[i])
  }
}

///|
test "Patch::build_stereo rejects a StereoSignal from another builder" {
  let mut leaked : @graph.StereoSignal[Unit]? = None
  let _ = @graph.Patch::build_stereo(b => {
    let s = b.constant(0.5).pan(0.0)
    leaked = Some(s)
    s
  })
  let foreign = leaked.unwrap()
  let err : Result[Unit, @graph.PatchError] = try {
    let _ = @graph.Patch::build_stereo(_ => foreign)
    Ok(())
  } catch {
    e => Err(e)
  }
  @debug.assert_eq(err, Err(@graph.PatchError::CrossBuilderSignal))
}

///|
test "PatchBuilder::feedback wires mono feedback cycles without extra nodes" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build(b => {
    let input = b.constant(1.0)
    b.feedback(prev => (input + prev).gain(0.5).clip(1.0))
  })
  let audio = @graph.PatchRuntime(patch, context)
  assert_true(audio.has_feedback_edges())
  audio.process()
  // sample 0: (1.0 + 0.0) * 0.5 = 0.5
  // sample 1: (1.0 + 0.5) * 0.5 = 0.75
  // sample 2: (1.0 + 0.75) * 0.5 = 0.875
  // sample 3: (1.0 + 0.875) * 0.5 = 0.9375
  assert_eq(audio.output().left[0], (0.5 : Float))
  assert_eq(audio.output().left[1], (0.75 : Float))
  assert_eq(audio.output().left[2], (0.875 : Float))
  assert_eq(audio.output().left[3], (0.9375 : Float))
}

///|
test "PatchBuilder::feedback works inside Patch::build_stereo" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=16,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build_stereo(b => {
    let osc = b.sine(b.constant(220.0))
    b.feedback(prev => (osc + prev).gain(0.25).clip(0.9)).pan(-0.5)
  })
  let audio = @graph.PatchRuntime(patch, context)
  @debug.assert_eq(audio.channels(), @graph.Channels::Stereo)
  assert_true(audio.has_feedback_edges())
  audio.process()
  assert_true(audio.output().left.any(s => s != 0.0))
}

///|
test "Patch::build rejects foreign Signal across operators and feedback" {
  let mut leaked : @graph.Signal[Unit]? = None
  let _ = @graph.Patch::build(b => {
    let s = b.constant(1.0)
    leaked = Some(s)
    s
  })
  let foreign = leaked.unwrap()
  let op_err : Result[Unit, @graph.PatchError] = try {
    let _ = @graph.Patch::build(b => {
      (b.constant(1.0) + foreign).gain(0.5) - b.constant(0.1)
    })
    Ok(())
  } catch {
    e => Err(e)
  }
  @debug.assert_eq(op_err, Err(@graph.PatchError::CrossBuilderSignal))

  let fb_err : Result[Unit, @graph.PatchError] = try {
    let _ = @graph.Patch::build(b => b.feedback(_ => foreign).gain(0.5))
    Ok(())
  } catch {
    e => Err(e)
  }
  @debug.assert_eq(fb_err, Err(@graph.PatchError::CrossBuilderSignal))
}

///|
test "PatchBuilder::bind omits default to inherit each slot's natural default" {
  let patch : @graph.Patch[String] = @graph.Patch::build_stereo(b => {
    let env = b.adsr(
      attack=b.bind("attack"),
      decay=b.bind("decay"),
      sustain=b.bind("sustain"),
      release=b.bind("release"),
    )
    b
    .sample_player(
      number=b.bind("sample"),
      pitch=b.bind("pitch"),
      speed=b.bind("speed"),
      begin=b.bind("begin"),
      end=b.bind("end"),
      loop_samples=b.bind("loop"),
    )
    .mixdown()
    .shaped_by(env, level=b.bind("level"))
    .lowpass(cutoff_hz=b.bind("cutoff", default=1200.0), q=b.bind("q"))
    .gain(b.bind("gain"))
    .clip(b.bind("clip"))
    .delay(
      max_delay_s=0.25,
      delay_s=b.bind("delay_s"),
      feedback=b.bind("feedback"),
    )
    .pan(b.bind("pan"))
  })
  let bindings = patch.bindings()
  @debug.assert_eq(bindings.default_value("attack"), Some(0.0))
  @debug.assert_eq(bindings.default_value("decay"), Some(0.0))
  @debug.assert_eq(bindings.default_value("sustain"), Some(1.0))
  @debug.assert_eq(bindings.default_value("release"), Some(0.0))
  @debug.assert_eq(bindings.default_value("sample"), Some(0.0))
  @debug.assert_eq(bindings.default_value("pitch"), Some(60.0))
  @debug.assert_eq(bindings.default_value("speed"), Some(1.0))
  @debug.assert_eq(bindings.default_value("begin"), Some(0.0))
  @debug.assert_eq(bindings.default_value("end"), Some(1.0))
  @debug.assert_eq(bindings.default_value("loop"), Some(0.0))
  @debug.assert_eq(bindings.default_value("level"), Some(1.0))
  @debug.assert_eq(bindings.default_value("cutoff"), Some(1200.0))
  @debug.assert_eq(bindings.default_value("q"), Some(0.707))
  @debug.assert_eq(bindings.default_value("gain"), Some(1.0))
  @debug.assert_eq(bindings.default_value("clip"), Some(1.0))
  @debug.assert_eq(bindings.default_value("delay_s"), Some(0.25))
  @debug.assert_eq(bindings.default_value("feedback"), Some(0.0))
  @debug.assert_eq(bindings.default_value("pan"), Some(0.0))
}

///|
test "unused PatchBuilder::bind raises UnusedBinding" {
  let err : Result[Unit, @graph.PatchError] = try {
    let _ : @graph.Patch[String] = @graph.Patch::build(b => {
      let _unused = b.bind("never_attached", default=0.5)
      b.sine(440.0).gain(b.bind("level", default=0.25))
    })
    Ok(())
  } catch {
    e => Err(e)
  }
  @debug.assert_eq(err, Err(@graph.PatchError::UnusedBinding))
}

///|
test "PatchBuilder::bind without default on cutoff_hz or oscillator frequency raises MissingDefault" {
  let cutoff_err : Result[Unit, @graph.PatchError] = try {
    let _ : @graph.Patch[String] = @graph.Patch::build(b => {
      b.sine(440.0).lowpass(cutoff_hz=b.bind("cutoff"))
    })
    Ok(())
  } catch {
    e => Err(e)
  }
  @debug.assert_eq(
    cutoff_err,
    Err(@graph.PatchError::MissingDefault(argument="cutoff_hz")),
  )

  let freq_err : Result[Unit, @graph.PatchError] = try {
    let _ : @graph.Patch[String] = @graph.Patch::build(b => {
      b.sine(b.bind("freq"))
    })
    Ok(())
  } catch {
    e => Err(e)
  }
  @debug.assert_eq(
    freq_err,
    Err(@graph.PatchError::MissingDefault(argument="freq")),
  )
}

///|
test "oscillator accepts BoundParam directly with identical output to PatchBuilder::param" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=32,
  )
  let bound_patch : @graph.Patch[String] = @graph.Patch::build(b => {
    b.saw(b.bind("note", default=440.0, unit=MidiToHz))
  })
  let param_patch : @graph.Patch[String] = @graph.Patch::build(b => {
    b.saw(b.param("note", default=440.0, unit=MidiToHz))
  })
  let bound_rt = @graph.PatchRuntime(bound_patch, context)
  let param_rt = @graph.PatchRuntime(param_patch, context)
  assert_true(bound_rt.set("note", 60.0) is Applied)
  assert_true(param_rt.set("note", 60.0) is Applied)
  bound_rt.process()
  param_rt.process()
  @debug.assert_eq(bound_rt.output().left, param_rt.output().left)
}

///|
test "Patch::build rejects foreign BoundParam from another builder" {
  let mut leaked : @graph.BoundParam? = None
  let _ : @graph.Patch[String] = @graph.Patch::build(b => {
    let param = b.bind("foreign", default=0.5)
    leaked = Some(param)
    b.sine(440.0).gain(param)
  })
  let foreign = leaked.unwrap()
  let err : Result[Unit, @graph.PatchError] = try {
    let _ : @graph.Patch[String] = @graph.Patch::build(b => {
      b.sine(440.0).gain(foreign)
    })
    Ok(())
  } catch {
    e => Err(e)
  }
  @debug.assert_eq(err, Err(@graph.PatchError::CrossBuilderSignal))
}

///|
test "oscillator accepts Double directly with identical output to constant signal" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=32,
  )
  let literal_patch : @graph.Patch[Unit] = @graph.Patch::build(b => {
    b.sine(440.0).lowpass(cutoff_hz=1200.0)
  })
  let signal_patch : @graph.Patch[Unit] = @graph.Patch::build(b => {
    b.sine(b.constant(440.0)).lowpass(cutoff_hz=1200.0, q=0.707)
  })
  let literal_rt = @graph.PatchRuntime(literal_patch, context)
  let signal_rt = @graph.PatchRuntime(signal_patch, context)
  literal_rt.process()
  signal_rt.process()
  @debug.assert_eq(literal_rt.output().left, signal_rt.output().left)
}

///|
test "Patch::rename_keys changes only the names of its controls" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.param("a", default=0.25) + p.param("b", default=0.5)
  })
  let renamed = patch.rename_keys(key => (key, 7))
  assert_true(renamed.same_topology(patch))
  assert_true(renamed.control(("a", 8)) is None)
  guard renamed.control(("b", 7)) is Some(b) else { fail("b keeps its target") }
  let audio = @graph.PatchRuntime(renamed, context)
  assert_eq(audio.set_handle(b, 1.0), Applied)
  audio.process()
  assert_true(audio.output().left.all(sample => sample == 1.25))
}

///|
/// Two of the kinds of state that a graph can have, and a value that a host can set.
fn echoing(gain : Double) -> @graph.Patch[Ctl] raise @graph.PatchError {
  @graph.Patch::build(p => {
    let dry = p
      .saw(p.constant(220.0))
      .gain(p.bind(Ctl::Param("gain", Gain), default=gain))
    dry + dry.ago(p.constant(0.003), longest_s=0.01)
  })
}

///|
test "another runtime starts as its patch does, whatever the first one played" {
  let ctx = channels_context()
  let blocks = (runtime : @graph.PatchRuntime[Ctl]) => {
    [
      for _ in 0..<20 => {
        runtime.process()
        runtime.output().left.to_owned()
      }
    ]
  }
  let first = @graph.PatchRuntime(echoing(0.5), ctx, glides=true)
  assert_true(first.set(Ctl::Param("gain", Gain), 0.1) is Applied)
  ignore(blocks(first))
  let another = first.another()
  let new = @graph.PatchRuntime(echoing(0.5), ctx, glides=true)
  // Told while it plays, so that a glide is compared too.
  let tell = (runtime : @graph.PatchRuntime[Ctl]) => {
    let before = blocks(runtime)
    assert_true(runtime.set(Ctl::Param("gain", Gain), 0.9) is Applied)
    before + blocks(runtime)
  }
  // The first one goes on in between, and is not heard in the other.
  ignore(blocks(first))
  assert_true(tell(another) == tell(new))
  // After a swap it is the patch that plays then.
  let next = @graph.PatchRuntime(echoing(0.25), ctx, glides=true)
  first.swap(echoing(0.25))
  ignore(blocks(first))
  assert_true(blocks(first.another()) == blocks(next))
}
