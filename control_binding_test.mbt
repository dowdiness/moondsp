///|
test "build: a binding on a node optimize_graph eliminated returns the first one's OrphanBinding" {
  let result : Result[@moondsp.Patch[String], @moondsp.PatchError] = Ok(
    @moondsp.Patch::build(p => {
      let osc = p.oscillator(p.constant(440.0), waveform=Sine)
      let _ = p
        .oscillator(p.constant(880.0), waveform=Sine)
        .gain(0.5, bind=@moondsp.ParamBind("orphan_a"))
        .gain(0.5, bind=@moondsp.ParamBind("orphan_b"))
      osc.gain(0.3)
    }),
  ) catch {
    e => Err(e)
  }
  assert_true(result is Err(@moondsp.PatchError::OrphanBinding(0, _)))
}

///|
test "build: invalid scale takes precedence over OrphanBinding" {
  let bad_scale : Result[@moondsp.Patch[String], @moondsp.PatchError] = Ok(
    @moondsp.Patch::build(p => {
      let _ = p
        .oscillator(p.constant(880.0), waveform=Sine)
        .gain(0.5, bind=@moondsp.ParamBind("k", scale=0.0))
      p.oscillator(p.param("k", default=440.0), waveform=Sine).gain(0.3)
    }),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_scale is Err(@moondsp.PatchError::InvalidScale(0)))
}

///|
test "build: constant-fed source and Gain bindings remain valid" {
  let patch : @moondsp.Patch[String] = @moondsp.Patch::build(p => {
    p.param("base", default=1.0).gain(0.3, bind=@moondsp.ParamBind("gain"))
  })
  @debug.assert_eq(patch.bindings().length(), 2)
}

///|
test "an empty map builds on any template and binds nothing" {
  let patch : @moondsp.Patch[String] = @moondsp.Patch::build(p => {
    let osc = p.oscillator(p.constant(440.0), waveform=Sine)
    let _ = p.oscillator(p.constant(880.0), waveform=Sine)
    osc.gain(0.3)
  })
  @debug.assert_eq(patch.bindings().length(), 0)
}

///|
test "binding defaults belong to each validated template" {
  let original = (
    @moondsp.Patch::build(p => {
      p.oscillator(p.param("note", default=440.0), waveform=Sine)
    }) : @moondsp.Patch[String]).bindings()
  let changed = (
    @moondsp.Patch::build(p => {
      p.oscillator(p.param("note", default=880.0), waveform=Sine)
    }) : @moondsp.Patch[String]).bindings()
  assert_eq(original.default_value("note"), Some(440.0))
  assert_eq(changed.default_value("note"), Some(880.0))
  assert_eq(original.default_value("missing"), None)
}

///|
test "bindings convert score units and route voice-frame keys" {
  let map = (
    @moondsp.Patch::build(p => {
      let osc = p.oscillator(
        p.param("note", default=440.0, unit=MidiToHz),
        waveform=Sine,
      )
      let env = p.adsr(
        attack=0.005,
        decay=0.01,
        sustain=1.0,
        release=0.05,
        attack_bind=@moondsp.ParamBind("attack"),
      )
      @moondsp.VoiceParam::Pan.bind_to(p, "pan")
      osc.apply_envelope(env, level=1.0)
    }) : @moondsp.Patch[String]).bindings()
  // A graph target converts score units: 440 × 2^((60 − 69) / 12).
  guard map.bindings("note").unwrap()[0] is Param(_, unit~, scale~) else {
    fail("expected the oscillator's frequency")
  }
  assert_true((unit.convert(60.0) * scale - 261.6255653006).abs() < 0.000001)
  // Voice-frame keys bind a cell of the graph, not a graph parameter.
  @debug.assert_eq(map.bindings("pan").unwrap().length(), 1)
  assert_true(
    map.bindings("pan").unwrap()[0] is Value(_, min=-1.0, max=1.0, ..),
  )
  // Defaults read back in score units: 440 Hz is MIDI 69.
  assert_true((map.default_value("note").unwrap() - 69.0).abs() < 0.000000001)
  @debug.assert_eq(map.default_value("attack"), Some(0.005))
  @debug.assert_eq(map.default_value("pan"), Some(0.0))
  let cells = []
  let controls = { "note": 60.0, "pan": -1.0 }
  for binding in map.in_order() {
    if binding is (key, Value(_, name~, ..)) && controls.get(key) is Some(value) {
      cells.push((name, value))
    }
  }
  @debug.assert_eq(cells, [("voice.pan", -1.0)])
}

///|
test "one key drives several targets, each at its own scale" {
  let map = (
    @moondsp.Patch::build(p => {
      let osc = p.oscillator(
        p.param("note", default=220.0, unit=MidiToHz),
        waveform=Sine,
      )
      let osc2 = p.oscillator(
        p.param("note", default=440.0, unit=MidiToHz, scale=1.5),
        waveform=Sine,
      )
      @moondsp.VoiceParam::Gain.bind_to(p, "note")
      osc + osc2
    }) : @moondsp.Patch[String]).bindings()
  let controls = { "note": 69.0 }
  let note = map.bindings("note").unwrap()
  @debug.assert_eq(note.length(), 3)
  guard note[0] is Param(_, unit~, scale~) else {
    fail("expected the first oscillator's frequency")
  }
  @debug.assert_eq(unit.convert(69.0) * scale, 440.0)
  guard note[1] is Param(param, unit=MidiToHz, scale=1.5) &&
    param.param() is Value else {
    fail("expected the second oscillator's frequency at scale 1.5")
  }
  @debug.assert_eq(@moondsp.ControlUnit::MidiToHz.convert(69.0) * 1.5, 660.0)
  assert_true(note[2] is Value(_, name="voice.gain", min=0.0, ..))
  @debug.assert_eq(map.bindings("missing"), None)
  // The default reads back from the first binding: 220 Hz is MIDI 57.
  assert_true((map.default_value("note").unwrap() - 57.0).abs() < 0.000000001)
  // The key's voice-frame binding is a third target.
  let cells = []
  for binding in map.in_order() {
    if binding is (key, Value(_, name~, ..)) && controls.get(key) is Some(value) {
      cells.push((name, value))
    }
  }
  @debug.assert_eq(cells, [("voice.gain", 69.0)])
}

///|
test "a scale must be finite and non-zero, and divides the default" {
  let with_scale = (scale : Double) => {
    let r : Result[@moondsp.Patch[String], @moondsp.PatchError] = Ok(
      @moondsp.Patch::build(p => {
        p.oscillator(p.param("freq", default=440.0, scale~), waveform=Sine)
      }),
    ) catch {
      e => Err(e)
    }
    r.map(p => p.bindings())
  }
  for scale in [0.0, 0.0 / 0.0, 1.0 / 0.0] {
    @debug.assert_eq(
      with_scale(scale),
      Err(@moondsp.PatchError::InvalidScale(0)),
    )
  }
  // 440 Hz at scale 4 is 110 in score units; a negative scale is allowed.
  @debug.assert_eq(with_scale(4.0).unwrap().default_value("freq"), Some(110.0))
  @debug.assert_eq(
    with_scale(-2.0).unwrap().default_value("freq"),
    Some(-220.0),
  )
}
