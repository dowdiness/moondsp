///|
test "GraphDocument rejects duplicate names" {
  try
    @graph.GraphDocument::of([
      ("dup", @graph.DspNode::constant(1.0)),
      ("dup", @graph.DspNode::output("dup")),
    ])
  catch {
    @graph.GraphDocumentError::DuplicateNodeId(value) =>
      inspect(value, content="dup")
    _ => fail("expected duplicate node id error")
  } noraise {
    _ => fail("expected duplicate node id error")
  }
}
