///|
test "public graph facade smoke test covers source-facing graph API" {
  let doc = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(1.0)),
    ("amp", @graph.DspNode::gain("src", 0.25)),
    ("out", @graph.DspNode::output("amp")),
  ])
  let template = @graph.AnalyzedGraph::analyze(doc)
  @debug.assert_eq(template.orphan_adsr_count(), 0)

  let control = @graph.GraphControl::set_param(
    "amp",
    @graph.GraphParamSlot::Value0,
    0.5,
  )
  assert_true(control.kind() is @graph.GraphControlKind::SetParam)
  @debug.assert_eq(control.node(), "amp")
  assert_true(control.slot() is @graph.GraphParamSlot::Value0)
  @debug.assert_eq(control.value(), 0.5)

  let amp = doc.node("amp").unwrap()
  assert_true(amp.kind() is @graph.DspNodeKind::Gain)
  assert_true(@graph.node_accepts_slot(amp, @graph.GraphParamSlot::Value0))
  assert_true(amp.can_delete())
}
