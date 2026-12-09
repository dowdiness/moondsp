///|
/// 4-node template where "orphan" has no downstream consumer and is eliminated
/// by optimize_graph.
fn orphan_template() -> @moondsp.Patch[Unit] raise @moondsp.PatchError {
  @moondsp.Patch([
    ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 440.0)),
    ("orphan", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 880.0)),
    ("amp", @moondsp.Node::gain("osc", 0.3)),
    ("out", @moondsp.Node::output("amp")),
  ])
}

///|
/// The bindings of `graph` bound to `bindings`.
fn[K : Eq] bind(
  graph : @moondsp.Patch[Unit],
  bindings : Array[@moondsp.Binding[K]],
) -> @moondsp.ControlBindingMap[K] raise @moondsp.PatchError {
  graph.with_controls(bindings).bindings()
}

///|
test "build: a node missing from the template returns UnknownNode" {
  let template = @moondsp.Patch([
    ("base", @moondsp.Node::constant(1.0)),
    ("out", @moondsp.Node::output("base")),
  ])
  @debug.assert_eq(
    Ok(
      bind(template, [
        @moondsp.Binding::param(key="note", node="missing", param=Frequency),
      ]),
    ) catch {
      e => Err(e)
    },
    Err(@moondsp.PatchError::UnknownNode(0, "missing")),
  )
}

///|
test "build: a key binding one parameter twice returns DuplicateGraphBinding, whatever its scale" {
  let template = @moondsp.Patch([
    ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 440.0)),
    ("amp", @moondsp.Node::gain("osc", 0.3)),
    ("out", @moondsp.Node::output("amp")),
  ])
  let result = Ok(
    bind(template, [
      @moondsp.Binding::param(key="freq", node="osc", param=Frequency),
      @moondsp.Binding::param(key="freq", node="amp", param=Gain),
      @moondsp.Binding::param(
        key="freq",
        node="osc",
        param=Frequency,
        scale=2.0,
      ),
    ]),
  ) catch {
    e => Err(e)
  }
  @debug.assert_eq(
    result,
    Err(@moondsp.PatchError::DuplicateGraphBinding(2, "osc", Frequency)),
  )
}

///|
test "build: multiple keys mapping to same node and param are allowed" {
  let template = @moondsp.Patch([
    ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 440.0)),
    ("out", @moondsp.Node::output("osc")),
  ])
  let result = Ok(
    bind(template, [
      @moondsp.Binding::param(key="freq", node="osc", param=Frequency),
      @moondsp.Binding::param(key="note", node="osc", param=Frequency),
    ]),
  ) catch {
    e => Err(e)
  }
  assert_true(result is Ok(_))
}

///|
test "build: a binding on a node optimize_graph eliminated returns the first one's OrphanBinding" {
  let template = orphan_template()
  let result = Ok(
    bind(template, [
      @moondsp.Binding::param(key="orphan_a", node="orphan", param=Frequency),
      @moondsp.Binding::param(key="orphan_b", node="orphan", param=Frequency),
    ]),
  ) catch {
    e => Err(e)
  }
  @debug.assert_eq(result, Err(@moondsp.PatchError::OrphanBinding(0, "orphan")))
}

///|
test "build: a binding with several errors reports duplicate, scale, node, param, then liveness" {
  let template = orphan_template()
  let first = @moondsp.Binding::Binding(
    key="k",
    target=Param(node="osc", param=Frequency, unit=Linear, scale=1.0),
  )
  // Each case has every error of the case after it, plus one more.
  let build = (target : @moondsp.ControlTarget) => {
    Ok(bind(template, [first, @moondsp.Binding::Binding(key="k", target~)])) catch {
      e => Err(e)
    }
  }
  @debug.assert_eq(
    build(Param(node="osc", param=Frequency, unit=Linear, scale=0.0)),
    Err(@moondsp.PatchError::DuplicateGraphBinding(1, "osc", Frequency)),
  )
  @debug.assert_eq(
    build(Param(node="absent", param=Frequency, unit=Linear, scale=0.0)),
    Err(@moondsp.PatchError::InvalidScale(1)),
  )
  @debug.assert_eq(
    build(Param(node="absent", param=Frequency, unit=Linear, scale=1.0)),
    Err(@moondsp.PatchError::UnknownNode(1, "absent")),
  )
  // The orphaned oscillator has no delay param.
  @debug.assert_eq(
    build(Param(node="orphan", param=DelayTime, unit=Linear, scale=1.0)),
    Err(@moondsp.PatchError::InvalidParamForNode(1, "orphan", DelayTime)),
  )
}

///|
test "build: constant-fed source and Gain bindings remain valid" {
  let template = @moondsp.Patch([
    ("base", @moondsp.Node::constant(1.0)),
    ("amp", @moondsp.Node::gain("base", 0.3)),
    ("out", @moondsp.Node::output("amp")),
  ])
  let bindings = bind(template, [
    @moondsp.Binding::param(key="base", node="base", param=Value),
    @moondsp.Binding::param(key="gain", node="amp", param=Gain),
  ])
  @debug.assert_eq(bindings.length(), 2)
}

///|
test "bind: adding to the bindings afterwards does not mutate the validated map" {
  let template = @moondsp.Patch([
    ("base", @moondsp.Node::constant(1.0)),
    ("out", @moondsp.Node::output("base")),
  ])
  let bindings = [@moondsp.Binding::param(key="freq", node="base", param=Value)]
  let map = bind(template, bindings)
  bindings.push(@moondsp.Binding::param(key="extra", node="base", param=Value))
  @debug.assert_eq(map.length(), 1)
}

///|
test "an empty map builds on any template and binds nothing" {
  let map = bind(orphan_template(), ([] : Array[@moondsp.Binding[String]]))
  @debug.assert_eq(map.length(), 0)
}

///|
test "binding defaults belong to each validated template" {
  let bindings = [
    @moondsp.Binding::param(key="note", node="osc", param=Frequency),
  ]
  let original = bind(
    @moondsp.Patch([
      ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 440.0)),
      ("out", @moondsp.Node::output("osc")),
    ]),
    bindings,
  )
  let changed = bind(
    @moondsp.Patch([
      ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 880.0)),
      ("out", @moondsp.Node::output("osc")),
    ]),
    bindings,
  )
  assert_eq(original.default_value("note"), Some(440.0))
  assert_eq(changed.default_value("note"), Some(880.0))
  assert_eq(original.default_value("missing"), None)
}

///|
test "bindings convert score units and route voice-frame keys" {
  let map = bind(
    @moondsp.Patch([
      ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 440.0)),
      (
        "env",
        @moondsp.Node::adsr(attack=0.005, decay=0.01, sustain=1.0, release=0.05),
      ),
      (
        "amp",
        @moondsp.Node::envelope_gain(input="osc", envelope="env", amount=1.0),
      ),
      ("out", @moondsp.Node::output("amp")),
    ]),
    [
      @moondsp.Binding::param(
        key="note",
        node="osc",
        param=Frequency,
        unit=MidiToHz,
      ),
      @moondsp.Binding::param(key="attack", node="env", param=Attack),
      @moondsp.VoiceParam::Pan.binding("pan"),
    ],
  )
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
  let template = @moondsp.Patch([
    ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 220.0)),
    ("osc2", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 440.0)),
    ("mix", @moondsp.Node::mix("osc", "osc2")),
    ("out", @moondsp.Node::output("mix")),
  ])
  let map = bind(template, [
    @moondsp.Binding::param(
      key="note",
      node="osc",
      param=Frequency,
      unit=MidiToHz,
    ),
    @moondsp.Binding::param(
      key="note",
      node="osc2",
      param=Frequency,
      unit=MidiToHz,
      scale=1.5,
    ),
    @moondsp.VoiceParam::Gain.binding("note"),
  ])
  let controls = { "note": 69.0 }
  let note = map.bindings("note").unwrap()
  @debug.assert_eq(note.length(), 3)
  guard note[0] is Param(first, unit~, scale~) && first.node() == "osc" else {
    fail("expected the first oscillator's frequency")
  }
  @debug.assert_eq(unit.convert(69.0) * scale, 440.0)
  guard note[1] is Param(param, unit=MidiToHz, scale=1.5) &&
    param.node() == "osc2" &&
    param.param() is Frequency else {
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
  let template = @moondsp.Patch([
    ("osc", @moondsp.Node::oscillator(@moondsp.Waveform::Sine, 440.0)),
    ("out", @moondsp.Node::output("osc")),
  ])
  let with_scale = (scale : Double) => {
    Ok(
      bind(template, [
        @moondsp.Binding::param(key="freq", node="osc", param=Frequency, scale~),
      ]),
    ) catch {
      e => Err(e)
    }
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
