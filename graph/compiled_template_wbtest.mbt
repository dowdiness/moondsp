///|
test "analyze: returns AnalyzedGraph with snapshot that survives caller mutation" {
  let document = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", DspNode::output("osc")),
  ])
  let entries = document.entries()
  let ct = AnalyzedGraph::analyze(document)
  entries[0] = ("osc", DspNode::constant(1.0))
  assert_true(ct.raw().node_at(0).kind() is @model.DspNodeKind::Oscillator)
}

///|
test "analyze: length matches input document length" {
  let document = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("gain", DspNode::gain("osc", 0.5)),
    ("out", DspNode::output("gain")),
  ])
  let ct = AnalyzedGraph::analyze(document)
  @debug.assert_eq(ct.raw().length(), 3)
}

///|
test "orphan_adsr_count: live ADSR returns 0" {
  let document = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    (
      "env",
      DspNode::adsr(
        attack_ms=10.0,
        decay_ms=100.0,
        sustain=0.7,
        release_ms=300.0,
      ),
    ),
    ("amp", DspNode::envelope_gain(input="osc", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let ct = AnalyzedGraph::analyze(document)
  @debug.assert_eq(ct.orphan_adsr_count(), 0)
}

///|
test "orphan_adsr_count: dead ADSR returns 1" {
  let document = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    (
      "env",
      DspNode::adsr(
        attack_ms=10.0,
        decay_ms=100.0,
        sustain=0.7,
        release_ms=300.0,
      ),
    ),
    ("gain", DspNode::gain("osc", 0.3)),
    ("out", DspNode::output("gain")),
  ])
  let ct = AnalyzedGraph::analyze(document)
  @debug.assert_eq(ct.orphan_adsr_count(), 1)
}

///|
test "orphan_adsr_count: multiple dead ADSRs returns correct count" {
  let document = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    (
      "env_a",
      DspNode::adsr(
        attack_ms=10.0,
        decay_ms=100.0,
        sustain=0.7,
        release_ms=300.0,
      ),
    ),
    (
      "env_b",
      DspNode::adsr(attack_ms=5.0, decay_ms=50.0, sustain=0.5, release_ms=100.0),
    ),
    (
      "env_c",
      DspNode::adsr(attack_ms=1.0, decay_ms=10.0, sustain=0.9, release_ms=20.0),
    ),
    ("gain", DspNode::gain("osc", 0.3)),
    ("out", DspNode::output("gain")),
  ])
  let ct = AnalyzedGraph::analyze(document)
  @debug.assert_eq(ct.orphan_adsr_count(), 3)
}

///|
test "is_node_live: surviving node returns true" {
  let ct = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
      ("out", DspNode::output("osc")),
    ]),
  )
  assert_true(ct.raw().is_node_live(ct.raw().position("osc")))
  assert_true(ct.raw().is_node_live(ct.raw().position("out")))
}

///|
test "is_node_live: eliminated node returns false" {
  let ct = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
      (
        "env",
        DspNode::adsr(
          attack_ms=10.0,
          decay_ms=100.0,
          sustain=0.7,
          release_ms=300.0,
        ),
      ),
      ("gain", DspNode::gain("osc", 0.3)),
      ("out", DspNode::output("gain")),
    ]),
  )
  assert_false(ct.raw().is_node_live(ct.raw().position("env")))
  assert_true(ct.raw().is_node_live(ct.raw().position("osc")))
  assert_true(ct.raw().is_node_live(ct.raw().position("gain")))
  assert_true(ct.raw().is_node_live(ct.raw().position("out")))
}

///|
/// B5: adsr_nodes count + orphan_adsr_count equals total ADSRs.
test "B5: adsr_nodes accounts for all authoring ADSRs" {
  let document = GraphDocument::of([
    ("osc", DspNode::oscillator(@dsp.Waveform::Sine, 440.0)),
    (
      "env",
      DspNode::adsr(
        attack_ms=10.0,
        decay_ms=50.0,
        sustain=0.5,
        release_ms=100.0,
      ),
    ),
    ("amp", DspNode::envelope_gain(input="osc", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let t = AnalyzedGraph::analyze(document)
  let live = t.adsr_nodes()
  @debug.assert_eq(live.length() + t.orphan_adsr_count(), 1)
  @debug.assert_eq(live[0], "env")
  assert_true(t.raw().is_node_live(t.raw().position(live[0])))
}

///|
/// B5: orphan ADSR excluded from adsr_nodes.
test "B5: orphan ADSR is excluded from adsr_nodes" {
  let document = GraphDocument::of([
    ("osc", DspNode::oscillator(@dsp.Waveform::Sine, 440.0)),
    (
      "env",
      DspNode::adsr(
        attack_ms=10.0,
        decay_ms=50.0,
        sustain=0.5,
        release_ms=100.0,
      ),
    ),
    ("out", DspNode::output("osc")),
  ])
  let t = AnalyzedGraph::analyze(document)
  @debug.assert_eq(t.adsr_nodes().length(), 0)
  @debug.assert_eq(t.orphan_adsr_count(), 1)
}

///|
/// B6: adsr_nodes preserves authoring order.
test "B6: adsr_nodes preserves authoring order" {
  let document = GraphDocument::of([
    (
      "env_a",
      DspNode::adsr(
        attack_ms=10.0,
        decay_ms=50.0,
        sustain=0.5,
        release_ms=100.0,
      ),
    ),
    ("osc", DspNode::oscillator(@dsp.Waveform::Sine, 440.0)),
    (
      "env_b",
      DspNode::adsr(attack_ms=5.0, decay_ms=25.0, sustain=0.7, release_ms=50.0),
    ),
    ("amp_a", DspNode::envelope_gain(input="osc", envelope="env_a", amount=1.0)),
    ("amp_b", DspNode::envelope_gain(input="osc", envelope="env_b", amount=1.0)),
    ("mix", DspNode::mix("amp_a", "amp_b")),
    ("out", DspNode::output("mix")),
  ])
  let live = AnalyzedGraph::analyze(document).adsr_nodes()
  @debug.assert_eq(live.length(), 2)
  @debug.assert_eq(live[0], "env_a")
  @debug.assert_eq(live[1], "env_b")
}

///|
test "AnalyzedGraph equality treats unchanged NaN templates as equal" {
  let left = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("constant", DspNode::constant(0.0 / 0.0)),
      ("out", DspNode::output("constant")),
    ]),
  )
  let right = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("constant", DspNode::constant(0.0 / 0.0)),
      ("out", DspNode::output("constant")),
    ]),
  )
  assert_true(left == right)
}

///|
test "AnalyzedGraph equality keeps authoring-only dead nodes visible" {
  let left = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("constant", DspNode::constant(1.0)),
      ("out", DspNode::output("constant")),
    ]),
  )
  let right = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("constant", DspNode::constant(1.0)),
      ("dead", DspNode::constant(2.0)),
      ("out", DspNode::output("constant")),
    ]),
  )
  assert_false(left == right)
}
