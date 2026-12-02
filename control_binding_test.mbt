///|
/// 4-node template where "orphan" has no downstream consumer and is eliminated
/// by optimize_graph.
fn orphan_template() -> @moondsp.GraphDocument raise @moondsp.GraphDocumentError {
  @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
    ("orphan", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 880.0)),
    ("amp", @moondsp.DspNode::gain("osc", 0.3)),
    ("out", @moondsp.DspNode::output("amp")),
  ])
}

///|
test "build: a node missing from the template returns UnknownNode" {
  let template = @moondsp.AnalyzedGraph::analyze(
    @moondsp.GraphDocument::of([
      ("base", @moondsp.DspNode::constant(1.0)),
      ("out", @moondsp.DspNode::output("base")),
    ]),
  )
  @debug.assert_eq(
    @moondsp.ControlBindingBuilder()
    .bind(key="note", node="missing", slot=Value0)
    .build(template),
    Err(@moondsp.ControlBindingError::UnknownNode("missing")),
  )
}

///|
test "build: a key binding one parameter twice returns DuplicateGraphBinding, whatever its scale" {
  let template = @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
    ("amp", @moondsp.DspNode::gain("osc", 0.3)),
    ("out", @moondsp.DspNode::output("amp")),
  ])
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="freq", node="osc", slot=Value0)
    .bind(key="freq", node="amp", slot=Value0)
    .bind(key="freq", node="osc", slot=Value0, scale=2.0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
  @debug.assert_eq(
    result,
    Err(
      @moondsp.ControlBindingError::DuplicateGraphBinding("freq", "osc", Value0),
    ),
  )
}

///|
test "build: multiple keys mapping to same node and slot are allowed" {
  let template = @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
    ("out", @moondsp.DspNode::output("osc")),
  ])
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="freq", node="osc", slot=Value0)
    .bind(key="note", node="osc", slot=Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
  assert_true(result is Ok(_))
}

///|
test "build: a binding on a node optimize_graph eliminated returns the first one's OrphanBinding" {
  let result = @moondsp.ControlBindingBuilder()
    .bind(key="orphan_a", node="orphan", slot=Value0)
    .bind(key="orphan_b", node="orphan", slot=Value0)
    .build(@moondsp.AnalyzedGraph::analyze(orphan_template()))
  @debug.assert_eq(
    result,
    Err(@moondsp.ControlBindingError::OrphanBinding("orphan_a", "orphan")),
  )
}

///|
test "build: a binding with several errors reports duplicate, scale, node, slot, then liveness" {
  let template = @moondsp.AnalyzedGraph::analyze(orphan_template())
  let first = @moondsp.ControlBinding::ControlBinding(
    key="k",
    target=Graph(node="osc", slot=Value0, unit=Linear, scale=1.0),
  )
  // Each case has every error of the case after it, plus one more.
  let build = (target : @moondsp.ControlTarget) => {
    @moondsp.ControlBindingBuilder()
    .add(first)
    .add(@moondsp.ControlBinding::ControlBinding(key="k", target~))
    .build(template)
  }
  @debug.assert_eq(
    build(Graph(node="osc", slot=Value0, unit=Linear, scale=0.0)),
    Err(@moondsp.ControlBindingError::DuplicateGraphBinding("k", "osc", Value0)),
  )
  @debug.assert_eq(
    build(Graph(node="absent", slot=Value0, unit=Linear, scale=0.0)),
    Err(@moondsp.ControlBindingError::InvalidScale("k")),
  )
  @debug.assert_eq(
    build(Graph(node="absent", slot=Value0, unit=Linear, scale=1.0)),
    Err(@moondsp.ControlBindingError::UnknownNode("absent")),
  )
  // The orphaned oscillator has no delay slot.
  @debug.assert_eq(
    build(Graph(node="orphan", slot=DelaySamples, unit=Linear, scale=1.0)),
    Err(
      @moondsp.ControlBindingError::InvalidSlotForNode("orphan", DelaySamples),
    ),
  )
}

///|
test "build: constant-fed source and Gain bindings remain valid" {
  let template = @moondsp.GraphDocument::of([
    ("base", @moondsp.DspNode::constant(1.0)),
    ("amp", @moondsp.DspNode::gain("base", 0.3)),
    ("out", @moondsp.DspNode::output("amp")),
  ])
  let bindings = @moondsp.ControlBindingBuilder()
    .bind(key="base", node="base", slot=Value0)
    .bind(key="gain", node="amp", slot=Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
    .unwrap()
  @debug.assert_eq(bindings.length(), 2)
}

///|
test "build: post-build bind does not mutate validated map" {
  let template = @moondsp.GraphDocument::of([
    ("base", @moondsp.DspNode::constant(1.0)),
    ("out", @moondsp.DspNode::output("base")),
  ])
  let builder = @moondsp.ControlBindingBuilder().bind(
    key="freq",
    node="base",
    slot=Value0,
  )
  let map = builder.build(@moondsp.AnalyzedGraph::analyze(template)).unwrap()
  ignore(builder.bind(key="extra", node="base", slot=Value0))
  @debug.assert_eq(map.length(), 1)
}

///|
test "an empty map builds on any template and resolves nothing" {
  let map = (
      @moondsp.ControlBindingBuilder() : @moondsp.ControlBindingBuilder[String])
    .build(@moondsp.AnalyzedGraph::analyze(orphan_template()))
    .unwrap()
  @debug.assert_eq(map.resolve_controls(_ => Some(1.0)).length(), 0)
}

///|
test "resolve: present keys convert in binding order; missing and unbound keys are skipped" {
  let template = @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
    ("amp", @moondsp.DspNode::gain("osc", 0.3)),
    ("out", @moondsp.DspNode::output("amp")),
  ])
  let map = @moondsp.ControlBindingBuilder()
    .bind(key="gain", node="amp", slot=Value0)
    .bind(key="note", node="osc", slot=Value0)
    .build(@moondsp.AnalyzedGraph::analyze(template))
    .unwrap()
  let resolve = (controls : Map[String, Double]) => {
    map
    .resolve_controls(key => controls.get(key))
    .map(control => (control.node(), control.slot(), control.value()))
  }
  @debug.assert_eq(resolve({ "note": 60.0, "gain": 0.5 }), [
    ("amp", Value0, 0.5),
    ("osc", Value0, 60.0),
  ])
  @debug.assert_eq(resolve({ "gain": 0.8, "unknown": 99.0 }), [
    ("amp", Value0, 0.8),
  ])
}

///|
test "binding defaults belong to each validated template" {
  let builder = @moondsp.ControlBindingBuilder().bind(
    key="note",
    node="osc",
    slot=Value0,
  )
  let original = builder
    .build(
      @moondsp.AnalyzedGraph::analyze(
        @moondsp.GraphDocument::of([
          ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
          ("out", @moondsp.DspNode::output("osc")),
        ]),
      ),
    )
    .unwrap()
  let changed = builder
    .build(
      @moondsp.AnalyzedGraph::analyze(
        @moondsp.GraphDocument::of([
          ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 880.0)),
          ("out", @moondsp.DspNode::output("osc")),
        ]),
      ),
    )
    .unwrap()
  assert_eq(original.default_value("note"), Some(440.0))
  assert_eq(changed.default_value("note"), Some(880.0))
  assert_eq(original.default_value("missing"), None)
}

///|
test "bindings convert score units and route voice-frame keys" {
  let map = @moondsp.ControlBindingBuilder()
    .bind(key="note", node="osc", slot=Value0, unit=MidiToHz)
    .bind(key="attack", node="env", slot=Value0, unit=SecondsToMs)
    .bind_voice(key="pan", param=Pan)
    .build(
      @moondsp.AnalyzedGraph::analyze(
        @moondsp.GraphDocument::of([
          ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
          (
            "env",
            @moondsp.DspNode::adsr(
              attack_ms=5.0,
              decay_ms=10.0,
              sustain=1.0,
              release_ms=50.0,
            ),
          ),
          (
            "amp",
            @moondsp.DspNode::envelope_gain(
              input="osc",
              envelope="env",
              amount=1.0,
            ),
          ),
          ("out", @moondsp.DspNode::output("amp")),
        ]),
      ),
    )
    .unwrap()
  let controls = { "note": 60.0, "attack": 0.25, "pan": -1.0 }
  let result = map.resolve_controls(key => controls.get(key))
  // Voice-frame keys never become graph controls.
  @debug.assert_eq(result.length(), 2)
  // 440 × 2^((60 − 69) / 12)
  assert_true((result[0].value() - 261.6255653006).abs() < 0.000001)
  @debug.assert_eq(result[1].value(), 250.0)
  // Defaults read back in score units: 440 Hz is MIDI 69, 5 ms is 0.005 s.
  assert_true((map.default_value("note").unwrap() - 69.0).abs() < 0.000000001)
  @debug.assert_eq(map.default_value("attack"), Some(0.005))
  @debug.assert_eq(map.default_value("pan"), Some(0.0))
  let voice = []
  let controls = { "note": 60.0, "pan": -1.0 }
  for binding in map.in_order() {
    if binding is (key, Voice(param)) && controls.get(key) is Some(value) {
      voice.push((param, value))
    }
  }
  @debug.assert_eq(voice, [(@moondsp.VoiceParam::Pan, -1.0)])
}

///|
test "one key drives several targets, each at its own scale" {
  let template = @moondsp.AnalyzedGraph::analyze(
    @moondsp.GraphDocument::of([
      ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 220.0)),
      ("osc2", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
      ("mix", @moondsp.DspNode::mix("osc", "osc2")),
      ("out", @moondsp.DspNode::output("mix")),
    ]),
  )
  let map = @moondsp.ControlBindingBuilder()
    .bind(key="note", node="osc", slot=Value0, unit=MidiToHz)
    .bind(key="note", node="osc2", slot=Value0, unit=MidiToHz, scale=1.5)
    .bind_voice(key="note", param=Gain)
    .build(template)
    .unwrap()
  let controls = { "note": 69.0 }
  let result = map.resolve_controls(key => controls.get(key))
  @debug.assert_eq(result.length(), 2)
  @debug.assert_eq(result[0].node(), "osc")
  @debug.assert_eq(result[0].value(), 440.0)
  @debug.assert_eq(result[1].node(), "osc2")
  @debug.assert_eq(result[1].value(), 660.0)
  let note = map.bindings("note").unwrap()
  @debug.assert_eq(note.length(), 3)
  guard note[1] is Graph(param, unit=MidiToHz, scale=1.5) &&
    param.node() == "osc2" &&
    param.slot() is Value0 else {
    fail("expected the second oscillator's frequency at scale 1.5")
  }
  @debug.assert_eq(note[2], Voice(@moondsp.VoiceParam::Gain))
  @debug.assert_eq(map.bindings("missing"), None)
  // The default reads back from the first binding: 220 Hz is MIDI 57.
  assert_true((map.default_value("note").unwrap() - 57.0).abs() < 0.000000001)
  // The key's voice-frame binding is a third target.
  let voice = []
  for binding in map.in_order() {
    if binding is (key, Voice(param)) && controls.get(key) is Some(value) {
      voice.push((param, value))
    }
  }
  @debug.assert_eq(voice, [(@moondsp.VoiceParam::Gain, 69.0)])
}

///|
test "a scale must be finite and non-zero, and divides the default" {
  let template = @moondsp.AnalyzedGraph::analyze(
    @moondsp.GraphDocument::of([
      ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
      ("out", @moondsp.DspNode::output("osc")),
    ]),
  )
  let with_scale = (scale : Double) => {
    @moondsp.ControlBindingBuilder()
    .bind(key="freq", node="osc", slot=Value0, scale~)
    .build(template)
  }
  for scale in [0.0, 0.0 / 0.0, 1.0 / 0.0] {
    @debug.assert_eq(
      with_scale(scale),
      Err(@moondsp.ControlBindingError::InvalidScale("freq")),
    )
  }
  // 440 Hz at scale 4 is 110 in score units; a negative scale is allowed.
  @debug.assert_eq(with_scale(4.0).unwrap().default_value("freq"), Some(110.0))
  @debug.assert_eq(
    with_scale(-2.0).unwrap().default_value("freq"),
    Some(-220.0),
  )
}
