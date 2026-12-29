///|
test "vibrato unity bypass matches direct oscillator bit-for-bit" {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let direct : @graph.Patch[String] = @graph.Patch::build(p => {
    p.oscillator(p.param("note", default=440.0), waveform=Sine)
  })
  let with_vib : @graph.Patch[String] = @graph.Patch::build(p => {
    let vib = p.vibrato(rate=5.5, depth=0.0)
    p.oscillator(p.param("note", default=440.0), waveform=Sine, pitch_mod=vib)
  })
  let g1 = @graph.PatchRuntime(direct, ctx)
  let g2 = @graph.PatchRuntime(with_vib, ctx)
  for _ in 0..<4 {
    g1.process()
    g2.process()
    let l1 = g1.output().left
    let l2 = g2.output().left
    for i in 0..<128 {
      assert_eq(l2[i], l1[i])
    }
  }
}

///|
test "vibrato unity bypass propagates through Gain bit-for-bit" {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let direct : @graph.Patch[String] = @graph.Patch::build(p => {
    p.oscillator(p.param("note", default=220.0).gain(2.0), waveform=Saw)
  })
  let with_vib : @graph.Patch[String] = @graph.Patch::build(p => {
    let vib = p.vibrato(rate=5.5, depth=0.0)
    p.oscillator(
      p.param("note", default=220.0).gain(2.0),
      waveform=Saw,
      pitch_mod=vib,
    )
  })
  let g1 = @graph.PatchRuntime(direct, ctx)
  let g2 = @graph.PatchRuntime(with_vib, ctx)
  for _ in 0..<4 {
    g1.process()
    g2.process()
    let l1 = g1.output().left
    let l2 = g2.output().left
    for i in 0..<128 {
      assert_eq(l2[i], l1[i])
    }
  }
}

///|
test "vibrato modulates pitch when depth > 0 and does not block voice finish" {
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    let env = p.adsr(
      gate=p.gate("gate"),
      attack=0.0,
      decay=0.0,
      sustain=1.0,
      release=0.01,
    )
    let freq = p.param("note", default=440.0)
    let vib = p.vibrato(
      rate=p.bind("rate", default=6.0),
      depth=p.bind("depth", default=0.0),
    )
    p.oscillator(freq, waveform=Sine, pitch_mod=vib).shaped_by(env)
  })
  let gate = patch.gate_control("gate").unwrap()
  let depth = patch.control("depth").unwrap()
  let g_dry = @graph.PatchRuntime(patch, ctx)
  let g_wet = @graph.PatchRuntime(patch, ctx)
  let batch : @graph.ControlBatch[String] = @graph.ControlBatch(capacity=4)
  batch.gate_on(gate)
  assert_true(g_dry.apply(batch) is Applied)
  batch..clear()..gate_on(gate).set(depth, 2.0)
  assert_true(g_wet.apply(batch) is Applied)
  let mut max_diff = 0.0
  for _ in 0..<8 {
    g_dry.process()
    g_wet.process()
    let l_dry = g_dry.output().left
    let l_wet = g_wet.output().left
    for i in 0..<128 {
      let d = (l_wet[i] - l_dry[i]).to_double().abs()
      if d > max_diff {
        max_diff = d
      }
    }
  }
  assert_true(max_diff > 0.1)

  // Releasing the envelope lets the voice finish even while vibrato depth > 0.
  batch..clear().gate_off(gate)
  assert_true(g_wet.apply(batch) is Applied)
  let mut finished = false
  for _ in 0..<40 {
    g_wet.process()
    if g_wet.has_finished() {
      finished = true
      break
    }
  }
  assert_true(finished)
}

///|
test "sample_player pitch_mod unity matches unmodulated bit-for-bit and modulates when active" {
  let store = @dsp.SampleStore(
    max_entries=2,
    max_frames=FrameCount(256),
    capacity=ScalarCount(512),
  )
  let pcm = FixedArray::makei(256, i => {
    Float::from_double(@math.sin(i.to_double() * 0.2))
  })
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      pcm,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=64,
    samples=store,
  )
  let plain : @graph.Patch[String] = @graph.Patch::build_stereo(p => {
    p.sample_player(number=0.0, pitch=60.0, speed=1.0)
  })
  let modulated : @graph.Patch[String] = @graph.Patch::build_stereo(p => {
    let vib = p.vibrato(
      rate=p.bind("rate", default=8.0),
      depth=p.bind("depth", default=0.0),
    )
    p.sample_player(number=0.0, pitch=60.0, speed=1.0, pitch_mod=vib)
  })
  let g1 = @graph.PatchRuntime(plain, ctx)
  let g2 = @graph.PatchRuntime(modulated, ctx)
  g1.process()
  g2.process()
  let o1 = g1.output()
  let o2 = g2.output()
  for i in 0..<64 {
    assert_eq(o2.left[i], o1.left[i])
    assert_eq(o2.right[i], o1.right[i])
  }

  let mod_depth = modulated.control("depth").unwrap()
  let g3 = @graph.PatchRuntime(modulated, ctx)
  let mod_batch : @graph.ControlBatch[String] = @graph.ControlBatch(capacity=2)
  mod_batch.set(mod_depth, 3.0)
  assert_true(g3.apply(mod_batch) is Applied)
  let g_ref = @graph.PatchRuntime(plain, ctx)
  let mut max_diff = 0.0
  for _ in 0..<3 {
    g_ref.process()
    g3.process()
    let l_ref = g_ref.output().left
    let l_mod = g3.output().left
    for i in 0..<64 {
      let d = (l_mod[i] - l_ref[i]).to_double().abs()
      if d > max_diff {
        max_diff = d
      }
    }
  }
  assert_true(max_diff > 0.01)
}

///|
test "ControlFrequencyOscillator modulates before Nyquist wrapping" {
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=64)
  let direct_patch : @graph.Patch[String] = @graph.Patch::build(b => {
    b.sine(15000.0)
  })
  let mod_patch : @graph.Patch[String] = @graph.Patch::build(b => {
    b.sine(30000.0, pitch_mod=b.constant(0.5))
  })
  let direct = @graph.PatchRuntime(direct_patch, ctx)
  let modulated = @graph.PatchRuntime(mod_patch, ctx)
  direct.process()
  modulated.process()
  let l_direct = direct.output().left
  let l_mod = modulated.output().left
  for i in 0..<64 {
    assert_eq(l_mod[i], l_direct[i])
  }
}
