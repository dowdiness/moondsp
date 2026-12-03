///|
test "public graph facade smoke test covers source-facing graph API" {
  let doc = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(1.0)),
    ("amp", @graph.DspNode::gain("src", 0.25)),
    ("out", @graph.DspNode::output("amp")),
  ])
  let template = @graph.AnalyzedGraph::analyze(doc)
  @debug.assert_eq(template.orphan_adsr_count(), 0)

  let bound = @graph.BoundTemplate::of(template, [
    @graph.ControlBinding::graph(key="level", node="amp", param=Amount),
  ])
  assert_true(bound.slot("level") is Some(_))

  let amp = doc.node("amp").unwrap()
  assert_true(amp.kind() is @graph.DspNodeKind::Gain)
  assert_true(amp.can_delete())
}
