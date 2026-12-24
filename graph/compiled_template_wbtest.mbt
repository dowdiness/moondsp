///|
test "analyze: length matches input node count" {
  let (raw, _) = @template.AnalyzedGraph::analyze([
    @model.DspNode::Oscillator(waveform=Waveform::Sine, frequency=440.0),
    @model.DspNode::Gain(input=0, amount=0.5, envelope=None),
    @model.DspNode::Output(input=1),
  ])
  let ct : AnalyzedGraph = { raw, }
  @debug.assert_eq(ct.raw().length(), 3)
}

///|
test "live_position: a surviving node has one" {
  let (raw, _) = @template.AnalyzedGraph::analyze([
    @model.DspNode::Oscillator(waveform=Waveform::Sine, frequency=440.0),
    @model.DspNode::Output(input=0),
  ])
  let ct : AnalyzedGraph = { raw, }
  assert_true(ct.raw().live_position(0) is Some(_))
  assert_true(ct.raw().live_position(1) is Some(_))
}

///|
test "live_position: an eliminated node has none" {
  let (raw, _) = @template.AnalyzedGraph::analyze([
    @model.DspNode::Oscillator(waveform=Waveform::Sine, frequency=440.0),
    @model.DspNode::Adsr(attack=0.01, decay=0.1, sustain=0.7, release=0.3),
    @model.DspNode::Gain(input=0, amount=0.3, envelope=None),
    @model.DspNode::Output(input=2),
  ])
  let ct : AnalyzedGraph = { raw, }
  assert_true(ct.raw().live_position(1) is None)
  assert_true(ct.raw().live_position(0) is Some(_))
  assert_true(ct.raw().live_position(2) is Some(_))
  assert_true(ct.raw().live_position(3) is Some(_))
}

///|
/// B5: a live ADSR is listed.
test "B5: envelope_nodes accounts for all authoring ADSRs" {
  let patch : Patch[Unit] = Patch::build(p => {
    let osc = p.oscillator(p.constant(440.0), waveform=Sine)
    let env = p.adsr(attack=0.01, decay=0.05, sustain=0.5, release=0.1)
    osc * env
  })
  let live = patch.envelope_nodes()
  @debug.assert_eq(live.length(), 1)
  @debug.assert_eq(live[0], 2)
}

///|
/// B5: orphan ADSR excluded from envelope_nodes.
test "B5: orphan ADSR is excluded from envelope_nodes" {
  let patch : Patch[Unit] = Patch::build(p => {
    let osc = p.oscillator(p.constant(440.0), waveform=Sine)
    ignore(p.adsr(attack=0.01, decay=0.05, sustain=0.5, release=0.1))
    osc
  })
  @debug.assert_eq(patch.envelope_nodes().length(), 0)
}

///|
/// B6: envelope_nodes lists each live ADSR once.
test "B6: envelope_nodes lists each live ADSR once" {
  let patch : Patch[Unit] = Patch::build(p => {
    let env_a = p.adsr(attack=0.01, decay=0.05, sustain=0.5, release=0.1)
    let osc = p.oscillator(p.constant(440.0), waveform=Sine)
    let env_b = p.adsr(attack=0.005, decay=0.025, sustain=0.7, release=0.05)
    osc * env_a + osc * env_b
  })
  let live = patch.envelope_nodes()
  @debug.assert_eq(live.length(), 2)
  assert_true(live[0] != live[1])
}

///|
test "AnalyzedGraph equality keeps authoring-only dead nodes visible" {
  let (raw_left, _) = @template.AnalyzedGraph::analyze([
    @model.DspNode::Constant(value=1.0),
    @model.DspNode::Output(input=0),
  ])
  let (raw_right, _) = @template.AnalyzedGraph::analyze([
    @model.DspNode::Constant(value=1.0),
    @model.DspNode::Constant(value=2.0),
    @model.DspNode::Output(input=0),
  ])
  let left : AnalyzedGraph = { raw: raw_left, }
  let right : AnalyzedGraph = { raw: raw_right, }
  assert_false(left == right)
}
