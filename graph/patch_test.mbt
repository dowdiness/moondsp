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
  let audio = @graph.AudioPatch(patch, context)
  audio.process()
  // ((0.5 + 0.25) - 0.1) * 0.5 = 0.325
  assert_true(audio.left().all(sample => (sample - 0.325).abs() < 0.0001))
}

///|
test "Patch::build supports param, gate, named, and ControlStatus" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let synth : @graph.Patch[String] = @graph.Patch::build(p => {
    let freq = p.param("freq", default=220.0)
    let gate = p.gate("gate")
    let osc = p.saw(freq).named("osc")
    let env = p
      .adsr(gate~, attack=0.001, decay=0.05, sustain=0.8, release=0.05)
      .named("env")
    (osc * env)
    .lowpass(cutoff_hz=1200.0, q=1.0)
    .named("filter")
    .bind("cutoff", Cutoff)
    .gain(0.25)
    .named("amp")
    .bind("level", Gain)
  })

  // Named lookup via indexing operator
  assert_true(synth["osc"] is Some(_))
  assert_true(synth["filter"] is Some(_))
  assert_true(synth["missing"] is None)

  let audio = @graph.AudioPatch(synth, context)
  let cutoff = synth.control("cutoff").unwrap()
  let gate = synth.gate_control("gate").unwrap()
  let level = synth.control("level").unwrap()

  let batch : @graph.ControlUpdate[String] = @graph.ControlUpdate(capacity=4)
  assert_true(batch.set(cutoff, 3500.0))
  assert_true(batch.set(level, 0.4))
  assert_true(batch.gate_on(gate))
  assert_true(audio.apply(batch) is Applied)
  assert_true(audio.apply(batch).is_applied())

  audio.process()
  assert_true(audio.left().any(sample => sample != 0.0))

  // Invalid value returns flat ControlStatus::InvalidParamValue
  batch.clear()
  assert_true(batch.set(cutoff, 0.0 / 0.0))
  assert_true(audio.apply(batch) is InvalidParamValue)
  assert_true(
    audio.last_rejection()
    is Some(InvalidParamValue("cutoff", "filter", Cutoff, _, entry=Some(0))),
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
  let audio = @graph.AudioPatch(patch, context)
  let note = patch.control("note").unwrap()
  let batch : @graph.ControlUpdate[String] = @graph.ControlUpdate(capacity=2)
  assert_true(batch.set(note, 60.0))
  assert_true(audio.apply(batch) is Applied)
  audio.process()
  assert_true(audio.left().any(sample => sample != 0.0))
}

///|
test "Patch custom constructor, with_controls, and edit" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let base = @graph.Patch([
    ("src", @graph.Node::constant(1.0)),
    ("amp", @graph.Node::gain("src", 0.5)),
    ("out", @graph.Node::output("amp")),
  ])
  let wired = base.with_controls([
    @graph.Binding::param(key="level", node="amp", param=Gain),
  ])
  let edited = wired.edit([
    @graph.PatchEdit::Replace("src", @graph.Node::constant(0.5)),
  ])
  let audio = @graph.AudioPatch(edited, context)
  audio.process()
  assert_true(audio.left().all(sample => (sample - 0.25).abs() < 0.0001))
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
  let audio = @graph.AudioPatch(patch, context)
  audio.process()
  assert_true(audio.left().all(sample => (sample - 800.0).abs() < 0.01))
}

///|
test "Signal::named works even when called after downstream wiring" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    let src = p.constant(0.5)
    let scaled = src.gain(0.5)
    // Naming `src` after passing it to `gain` must still resolve cleanly.
    let _ = src.named("source").bind("val", Value)
    scaled
  })
  assert_true(patch["source"] is Some(_))
  let audio = @graph.AudioPatch(patch, context)
  audio.process()
  assert_true(audio.left().all(sample => (sample - 0.25).abs() < 0.0001))

  // Updating the late-named node via its control slot affects output.
  let val = patch.control("val").unwrap()
  let batch : @graph.ControlUpdate[String] = @graph.ControlUpdate(capacity=1)
  assert_true(batch.set(val, 1.0))
  assert_true(audio.apply(batch) is Applied)
  audio.process()
  assert_true(audio.left().all(sample => (sample - 0.5).abs() < 0.0001))
}

///|
test "Signal::named supports naming a node 'out' or 'n0' without collision" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    let unnamed = p.constant(0.25)
    let named_n0 = p.constant(0.5).named("n0")
    (unnamed + named_n0).named("out")
  })
  assert_true(patch["n0"] is Some(_))
  assert_true(patch["out"] is Some(_))
  let audio = @graph.AudioPatch(patch, context)
  audio.process()
  assert_true(audio.left().all(sample => (sample - 0.75).abs() < 0.0001))
}

///|
test "Patch::build rejects duplicate explicit node names" {
  let result : Result[@graph.Patch[Unit], @graph.PatchError] = Ok(
    @graph.Patch::build(p => {
      let a = p.constant(0.25).named("dup")
      let b = p.constant(0.5).named("dup")
      a + b
    }),
  ) catch {
    err => Err(err)
  }
  assert_true(result is Err(DuplicateNodeId("dup")))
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
test "Patch::edit preserves Cell initial value even when key also binds a graph param" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    let src = p.constant(0.8).named("src").bind("macro", Value)
    // Same key "macro" also drives a cell whose initial value (0.25) differs
    // from the primary graph target's default (0.8).
    p.value(key="macro", name="send", min=0.0, max=1.0, default=0.25)
    src
  })
  let edited = patch.edit([
    @graph.PatchEdit::Replace("src", @graph.Node::constant(0.6)),
  ])
  let audio = @graph.AudioPatch(edited, context)
  let send_cell = edited.value("send").unwrap()
  assert_true((audio.value(send_cell) - 0.25).abs() < 0.0001)
}

///|
test "ControlStatus covers gate, cell, and capacity errors" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    let gate = p.gate("gate")
    let env = p.adsr(gate~, attack=0.001, decay=0.05, sustain=0.5, release=0.05)
    p.value(key="send", name="send", min=0.0, max=1.0, default=0.5)
    p.saw(p.constant(220.0)) * env
  })
  let audio = @graph.AudioPatch(patch, context)
  let gate = patch.gate_control("gate").unwrap()
  let send = patch.control("send").unwrap()

  // Typed handles prevent cross-kind lookup
  assert_true(patch.control("gate") is None)
  assert_true(patch.gate_control("send") is None)

  // InvalidValue (cell out of [0.0, 1.0])
  let batch : @graph.ControlUpdate[String] = @graph.ControlUpdate(capacity=1)
  assert_true(batch.set(send, 1.5))
  assert_true(audio.apply(batch) is InvalidValue)

  // CapacityExceeded (batch capacity is 1, pushing 2 entries returns false)
  batch.clear()
  assert_true(batch.gate_on(gate))
  assert_false(batch.set(send, 0.5))
  assert_true(audio.apply(batch) is CapacityExceeded)

  // gate_off applies cleanly
  batch.clear()
  assert_true(batch.gate_off(gate))
  assert_true(audio.apply(batch) is Applied)
}

///|
test "AudioPatch custom constructor compiles Patch directly" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.constant(0.4).named("src").bind("v", Value)
  })
  let audio = @graph.AudioPatch(patch, context)
  audio.process()
  assert_true(audio.left().all(sample => (sample - 0.4).abs() < 0.0001))
  assert_true(audio.set("v", 0.9) is Applied)
  audio.process()
  assert_true(audio.left().all(sample => (sample - 0.9).abs() < 0.0001))
}

///|
test "LivePatch unifies live topology edit and crossfade swap" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  let patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.constant(0.5).named("src").bind("val", Value)
  })
  let live = @graph.LivePatch(patch, context, crossfade_samples=4)
  live.process()
  assert_true(live.left().all(sample => (sample - 0.5).abs() < 0.0001))

  // Live control update + live topology edit preserves edited topology
  assert_true(live.set("val", 0.75) is Applied)
  live.edit([@graph.PatchEdit::Replace("src", @graph.Node::constant(0.25))])
  // First block crossfades, second block is fully on the edited patch
  live.process()
  live.process()
  assert_true(live.left().all(sample => (sample - 0.25).abs() < 0.0001))

  // Full crossfade swap with a new AudioPatch
  let next_patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.constant(0.8).named("src").bind("val", Value)
  })
  live.swap(next_patch)
  live.process()
  live.process()
  assert_true(live.left().all(sample => (sample - 0.8).abs() < 0.0001))
}

///|
test "Signal::map_unit, remap, apply_envelope, and sine compose self-explanatorily" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=8,
  )
  let unit_patch : @graph.Patch[Unit] = @graph.Patch::build(patch => {
    // 0.5 in [0, 1] maps to 150.0 in [60, 240]
    patch.constant(0.5).map_unit(min=60.0, max=240.0)
  })
  let unit_audio = @graph.AudioPatch(unit_patch, context)
  unit_audio.process()
  assert_true(unit_audio.left().all(sample => (sample - 150.0).abs() < 0.01))

  let remap_patch : @graph.Patch[Unit] = @graph.Patch::build(patch => {
    // 2.0 in [0, 4] maps to 50.0 in [0, 100]
    patch
    .constant(2.0)
    .remap(from_min=0.0, from_max=4.0, to_min=0.0, to_max=100.0)
  })
  let remap_audio = @graph.AudioPatch(remap_patch, context)
  remap_audio.process()
  assert_true(remap_audio.left().all(sample => (sample - 50.0).abs() < 0.01))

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
    patch.sine(pitch_hz).apply_envelope(amp_env, level=0.8)
  })
  let kick_audio = @graph.AudioPatch(kick, context)
  let gate = kick.gate_control("gate").unwrap()
  let batch : @graph.ControlUpdate[String] = @graph.ControlUpdate(capacity=1)
  assert_true(batch.gate_on(gate))
  assert_true(kick_audio.apply(batch) is Applied)
  kick_audio.process()
  assert_true(kick_audio.left().any(sample => sample != 0.0))
}

///|
test "Patch::node_rate statically classifies Constant, ControlRate, and AudioRate" {
  let patch : @graph.Patch[String] = @graph.Patch::build(b => {
    let c = b.constant(2.0).named("c")
    let p = b.param("freq", default=440.0).named("p")
    let detuned = (p * c).named("detuned")
    let osc = b.sine(detuned).named("osc")
    let scaled = osc.gain(0.5).named("scaled")
    scaled
  })
  // Constant `c` is live because `p * c` is ControlRate (not constant-folded).
  @debug.assert_eq(patch.node_rate("c"), Some(@graph.SignalRate::Constant))
  @debug.assert_eq(patch.node_rate("p"), Some(@graph.SignalRate::ControlRate))
  @debug.assert_eq(
    patch.node_rate("detuned"),
    Some(@graph.SignalRate::ControlRate),
  )
  @debug.assert_eq(patch.node_rate("osc"), Some(@graph.SignalRate::AudioRate))
  @debug.assert_eq(
    patch.node_rate("scaled"),
    Some(@graph.SignalRate::AudioRate),
  )
  @debug.assert_eq(patch.node_rate("missing"), None)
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
  let audio = @graph.AudioPatch(patch, context)
  audio.process()
  let at_440 = audio.left().to_owned()

  // Compare with fixed 440 Hz oscillator
  let ref_patch : @graph.Patch[Unit] = @graph.Patch::build(b => {
    b.sine(b.constant(440.0))
  })
  let ref_audio = @graph.AudioPatch(ref_patch, context)
  ref_audio.process()
  @debug.assert_eq(at_440, ref_audio.left().to_owned())

  // Update param to 440.0 -> oscillator now runs at 880.0 Hz
  assert_true(audio.set("freq", 440.0) is Applied)
  audio.process()
  assert_true(audio.left().any(sample => sample != 0.0))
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
  assert_true(result is Err(MixedGateAndParamBinding(1)))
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
    .pan(0.8)
    .named("panner")
    .bind("pan", Position)
    .lowpass(cutoff_hz=4000.0, q=0.707)
    .bind("cutoff", Cutoff)
    .delay(max_delay=0.05, delay=0.0, feedback=0.0)
    .gain(0.9)
    .clip(0.95)
  })
  assert_true(patch.contains_node("panner"))
  let audio = @graph.AudioPatch(patch, context)
  @debug.assert_eq(audio.channels(), @graph.Channels::Stereo)
  audio.process()
  let mut right_peak : Float = 0.0
  let mut left_peak : Float = 0.0
  for i in 0..<32 {
    let l = audio.left()[i].abs()
    let r = audio.right()[i].abs()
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
    let l = audio.left()[i].abs()
    let r = audio.right()[i].abs()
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
  let audio = @graph.AudioPatch(patch, context)
  @debug.assert_eq(audio.channels(), @graph.Channels::Mono)
  audio.process()
  assert_true(audio.left().any(s => s != 0.0))
  for i in 0..<16 {
    assert_eq(audio.left()[i], audio.right()[i])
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
  let audio = @graph.AudioPatch(patch, context)
  assert_true(audio.has_feedback_edges())
  audio.process()
  // sample 0: (1.0 + 0.0) * 0.5 = 0.5
  // sample 1: (1.0 + 0.5) * 0.5 = 0.75
  // sample 2: (1.0 + 0.75) * 0.5 = 0.875
  // sample 3: (1.0 + 0.875) * 0.5 = 0.9375
  assert_eq(audio.left()[0], (0.5 : Float))
  assert_eq(audio.left()[1], (0.75 : Float))
  assert_eq(audio.left()[2], (0.875 : Float))
  assert_eq(audio.left()[3], (0.9375 : Float))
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
  let audio = @graph.AudioPatch(patch, context)
  @debug.assert_eq(audio.channels(), @graph.Channels::Stereo)
  assert_true(audio.has_feedback_edges())
  audio.process()
  assert_true(audio.left().any(s => s != 0.0))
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
