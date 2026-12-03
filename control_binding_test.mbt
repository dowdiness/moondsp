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
/// The bindings of `graph` bound to `bindings`.
fn[K : Eq] bind(
  graph : @moondsp.AnalyzedGraph,
  bindings : Array[@moondsp.ControlBinding[K]],
) -> Result[@moondsp.ControlBindingMap[K], @moondsp.ControlBindingError[K]] {
  @moondsp.BoundTemplate::of(graph, bindings).map(template => {
    template.bindings()
  })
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
    bind(template, [
      @moondsp.ControlBinding::graph(
        key="note",
        node="missing",
        param=Frequency,
      ),
    ]),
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
  let result = bind(@moondsp.AnalyzedGraph::analyze(template), [
    @moondsp.ControlBinding::graph(key="freq", node="osc", param=Frequency),
    @moondsp.ControlBinding::graph(key="freq", node="amp", param=Amount),
    @moondsp.ControlBinding::graph(
      key="freq",
      node="osc",
      param=Frequency,
      scale=2.0,
    ),
  ])
  @debug.assert_eq(
    result,
    Err(
      @moondsp.ControlBindingError::DuplicateGraphBinding(
        "freq",
        "osc",
        Frequency,
      ),
    ),
  )
}

///|
test "build: multiple keys mapping to same node and param are allowed" {
  let template = @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
    ("out", @moondsp.DspNode::output("osc")),
  ])
  let result = bind(@moondsp.AnalyzedGraph::analyze(template), [
    @moondsp.ControlBinding::graph(key="freq", node="osc", param=Frequency),
    @moondsp.ControlBinding::graph(key="note", node="osc", param=Frequency),
  ])
  assert_true(result is Ok(_))
}

///|
test "build: a binding on a node optimize_graph eliminated returns the first one's OrphanBinding" {
  let result = bind(@moondsp.AnalyzedGraph::analyze(orphan_template()), [
    @moondsp.ControlBinding::graph(
      key="orphan_a",
      node="orphan",
      param=Frequency,
    ),
    @moondsp.ControlBinding::graph(
      key="orphan_b",
      node="orphan",
      param=Frequency,
    ),
  ])
  @debug.assert_eq(
    result,
    Err(@moondsp.ControlBindingError::OrphanBinding("orphan_a", "orphan")),
  )
}

///|
test "build: a binding with several errors reports duplicate, scale, node, param, then liveness" {
  let template = @moondsp.AnalyzedGraph::analyze(orphan_template())
  let first = @moondsp.ControlBinding::ControlBinding(
    key="k",
    target=Graph(node="osc", param=Frequency, unit=Linear, scale=1.0),
  )
  // Each case has every error of the case after it, plus one more.
  let build = (target : @moondsp.ControlTarget) => {
    bind(template, [
      first,
      @moondsp.ControlBinding::ControlBinding(key="k", target~),
    ])
  }
  @debug.assert_eq(
    build(Graph(node="osc", param=Frequency, unit=Linear, scale=0.0)),
    Err(
      @moondsp.ControlBindingError::DuplicateGraphBinding("k", "osc", Frequency),
    ),
  )
  @debug.assert_eq(
    build(Graph(node="absent", param=Frequency, unit=Linear, scale=0.0)),
    Err(@moondsp.ControlBindingError::InvalidScale("k")),
  )
  @debug.assert_eq(
    build(Graph(node="absent", param=Frequency, unit=Linear, scale=1.0)),
    Err(@moondsp.ControlBindingError::UnknownNode("absent")),
  )
  // The orphaned oscillator has no delay param.
  @debug.assert_eq(
    build(Graph(node="orphan", param=DelayTime, unit=Linear, scale=1.0)),
    Err(@moondsp.ControlBindingError::InvalidParamForNode("orphan", DelayTime)),
  )
}

///|
test "build: constant-fed source and Gain bindings remain valid" {
  let template = @moondsp.GraphDocument::of([
    ("base", @moondsp.DspNode::constant(1.0)),
    ("amp", @moondsp.DspNode::gain("base", 0.3)),
    ("out", @moondsp.DspNode::output("amp")),
  ])
  let bindings = bind(@moondsp.AnalyzedGraph::analyze(template), [
    @moondsp.ControlBinding::graph(key="base", node="base", param=Value),
    @moondsp.ControlBinding::graph(key="gain", node="amp", param=Amount),
  ]).unwrap()
  @debug.assert_eq(bindings.length(), 2)
}

///|
test "bind: adding to the bindings afterwards does not mutate the validated map" {
  let template = @moondsp.GraphDocument::of([
    ("base", @moondsp.DspNode::constant(1.0)),
    ("out", @moondsp.DspNode::output("base")),
  ])
  let bindings = [
    @moondsp.ControlBinding::graph(key="freq", node="base", param=Value),
  ]
  let map = bind(@moondsp.AnalyzedGraph::analyze(template), bindings).unwrap()
  bindings.push(
    @moondsp.ControlBinding::graph(key="extra", node="base", param=Value),
  )
  @debug.assert_eq(map.length(), 1)
}

///|
test "an empty map builds on any template and resolves nothing" {
  let map = (
    bind(@moondsp.AnalyzedGraph::analyze(orphan_template()), []) :
    Result[@moondsp.ControlBindingMap[String], _]).unwrap()
  @debug.assert_eq(map.resolve_controls(_ => Some(1.0)).length(), 0)
}

///|
test "resolve: present keys convert in binding order; missing and unbound keys are skipped" {
  let template = @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
    ("amp", @moondsp.DspNode::gain("osc", 0.3)),
    ("out", @moondsp.DspNode::output("amp")),
  ])
  let map = bind(@moondsp.AnalyzedGraph::analyze(template), [
    @moondsp.ControlBinding::graph(key="gain", node="amp", param=Amount),
    @moondsp.ControlBinding::graph(key="note", node="osc", param=Frequency),
  ]).unwrap()
  let resolve = (controls : Map[String, Double]) => {
    map
    .resolve_controls(key => controls.get(key))
    .map(control => (control.node(), control.param(), control.value()))
  }
  @debug.assert_eq(resolve({ "note": 60.0, "gain": 0.5 }), [
    ("amp", Amount, 0.5),
    ("osc", Frequency, 60.0),
  ])
  @debug.assert_eq(resolve({ "gain": 0.8, "unknown": 99.0 }), [
    ("amp", Amount, 0.8),
  ])
}

///|
test "binding defaults belong to each validated template" {
  let bindings = [
    @moondsp.ControlBinding::graph(key="note", node="osc", param=Frequency),
  ]
  let original = bind(
    @moondsp.AnalyzedGraph::analyze(
      @moondsp.GraphDocument::of([
        ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
        ("out", @moondsp.DspNode::output("osc")),
      ]),
    ),
    bindings,
  ).unwrap()
  let changed = bind(
    @moondsp.AnalyzedGraph::analyze(
      @moondsp.GraphDocument::of([
        ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 880.0)),
        ("out", @moondsp.DspNode::output("osc")),
      ]),
    ),
    bindings,
  ).unwrap()
  assert_eq(original.default_value("note"), Some(440.0))
  assert_eq(changed.default_value("note"), Some(880.0))
  assert_eq(original.default_value("missing"), None)
}

///|
test "bindings convert score units and route voice-frame keys" {
  let map = bind(
    @moondsp.AnalyzedGraph::analyze(
      @moondsp.GraphDocument::of([
        ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
        (
          "env",
          @moondsp.DspNode::adsr(
            attack=0.005,
            decay=0.01,
            sustain=1.0,
            release=0.05,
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
    [
      @moondsp.ControlBinding::graph(
        key="note",
        node="osc",
        param=Frequency,
        unit=MidiToHz,
      ),
      @moondsp.ControlBinding::graph(key="attack", node="env", param=Attack),
      @moondsp.ControlBinding::voice(key="pan", param=Pan),
    ],
  ).unwrap()
  let controls = { "note": 60.0, "attack": 0.25, "pan": -1.0 }
  let result = map.resolve_controls(key => controls.get(key))
  // Voice-frame keys never become graph controls.
  @debug.assert_eq(result.length(), 2)
  // 440 × 2^((60 − 69) / 12)
  assert_true((result[0].value() - 261.6255653006).abs() < 0.000001)
  @debug.assert_eq(result[1].value(), 0.25)
  // Defaults read back in score units: 440 Hz is MIDI 69.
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
  let map = bind(template, [
    @moondsp.ControlBinding::graph(
      key="note",
      node="osc",
      param=Frequency,
      unit=MidiToHz,
    ),
    @moondsp.ControlBinding::graph(
      key="note",
      node="osc2",
      param=Frequency,
      unit=MidiToHz,
      scale=1.5,
    ),
    @moondsp.ControlBinding::voice(key="note", param=Gain),
  ]).unwrap()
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
    param.param() is Frequency else {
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
    bind(template, [
      @moondsp.ControlBinding::graph(
        key="freq",
        node="osc",
        param=Frequency,
        scale~,
      ),
    ])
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
