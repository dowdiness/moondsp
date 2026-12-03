///|
test "public graph facade smoke test covers source-facing graph API" {
  let doc = @graph.GraphDocument::of([
    ("src", @graph.DspNode::constant(1.0)),
    ("amp", @graph.DspNode::gain("src", 0.25)),
    ("out", @graph.DspNode::output("amp")),
  ])
  let template = @graph.AnalyzedGraph::analyze(doc)
  let bound = @graph.BoundTemplate::of(template, [
    @graph.ControlBinding::graph(key="level", node="amp", param=Amount),
  ])
  assert_true(bound.slot("level") is Some(_))

  let amp = doc.node("amp").unwrap()
  assert_true(amp.kind() is @graph.DspNodeKind::Gain)
  assert_true(amp.can_delete())
}
