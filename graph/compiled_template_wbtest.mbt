///|
test "analyze: returns AnalyzedGraph with snapshot that survives caller mutation" {
  let document = GraphDocument::of([
    ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
    ("out", DspNode::output("osc")),
  ])
  let entries = document.entries()
  let ct = AnalyzedGraph::analyze(document)
  entries[0] = ("osc", DspNode::constant(1.0))
  assert_true(ct.raw().node_at(0).kind() is DspNodeKind::Oscillator)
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
test "live_position: a surviving node has one" {
  let ct = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
      ("out", DspNode::output("osc")),
    ]),
  )
  assert_true(
    ct.raw().live_position(ct.raw().position("osc").unwrap()) is Some(_),
  )
  assert_true(
    ct.raw().live_position(ct.raw().position("out").unwrap()) is Some(_),
  )
}

///|
test "live_position: an eliminated node has none" {
  let ct = AnalyzedGraph::analyze(
    GraphDocument::of([
      ("osc", DspNode::oscillator(Waveform::Sine, 440.0)),
      ("env", DspNode::adsr(attack=0.01, decay=0.1, sustain=0.7, release=0.3)),
      ("gain", DspNode::gain("osc", 0.3)),
      ("out", DspNode::output("gain")),
    ]),
  )
  assert_true(ct.raw().live_position(ct.raw().position("env").unwrap()) is None)
  assert_true(
    ct.raw().live_position(ct.raw().position("osc").unwrap()) is Some(_),
  )
  assert_true(
    ct.raw().live_position(ct.raw().position("gain").unwrap()) is Some(_),
  )
  assert_true(
    ct.raw().live_position(ct.raw().position("out").unwrap()) is Some(_),
  )
}

///|
/// B5: a live ADSR is listed.
test "B5: adsr_nodes accounts for all authoring ADSRs" {
  let document = GraphDocument::of([
    ("osc", DspNode::oscillator(@dsp.Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.01, decay=0.05, sustain=0.5, release=0.1)),
    ("amp", DspNode::envelope_gain(input="osc", envelope="env", amount=1.0)),
    ("out", DspNode::output("amp")),
  ])
  let t = AnalyzedGraph::analyze(document)
  let live = t.adsr_nodes()
  @debug.assert_eq(live.length(), 1)
  @debug.assert_eq(live[0], "env")
  assert_true(
    t.raw().live_position(t.raw().position(live[0]).unwrap()) is Some(_),
  )
}

///|
/// B5: orphan ADSR excluded from adsr_nodes.
test "B5: orphan ADSR is excluded from adsr_nodes" {
  let document = GraphDocument::of([
    ("osc", DspNode::oscillator(@dsp.Waveform::Sine, 440.0)),
    ("env", DspNode::adsr(attack=0.01, decay=0.05, sustain=0.5, release=0.1)),
    ("out", DspNode::output("osc")),
  ])
  let t = AnalyzedGraph::analyze(document)
  @debug.assert_eq(t.adsr_nodes().length(), 0)
}

///|
/// B6: adsr_nodes lists each live ADSR once.
test "B6: adsr_nodes lists each live ADSR once" {
  let document = GraphDocument::of([
    ("env_a", DspNode::adsr(attack=0.01, decay=0.05, sustain=0.5, release=0.1)),
    ("osc", DspNode::oscillator(@dsp.Waveform::Sine, 440.0)),
    (
      "env_b",
      DspNode::adsr(attack=0.005, decay=0.025, sustain=0.7, release=0.05),
    ),
    ("amp_a", DspNode::envelope_gain(input="osc", envelope="env_a", amount=1.0)),
    ("amp_b", DspNode::envelope_gain(input="osc", envelope="env_b", amount=1.0)),
    ("mix", DspNode::mix("amp_a", "amp_b")),
    ("out", DspNode::output("mix")),
  ])
  let live = AnalyzedGraph::analyze(document).adsr_nodes()
  let names = Array::makei(live.length(), i => live[i])
  names.sort()
  @debug.assert_eq(names, ["env_a", "env_b"])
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
