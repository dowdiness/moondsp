///|
test "public graph facade smoke test covers source-facing graph API" {
  let doc = @graph.Patch([
    ("src", @graph.Node::constant(1.0)),
    ("amp", @graph.Node::gain("src", 0.25)),
    ("out", @graph.Node::output("amp")),
  ])
  let template = doc
  let bound = template.with_controls([
    @graph.Binding::param(key="level", node="amp", param=Gain),
  ])
  assert_true(bound.control("level") is Some(_))

  let amp = doc.node("amp").unwrap()
  assert_true(amp.kind() is @graph.NodeKind::Gain)
}
