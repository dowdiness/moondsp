///|
fn unwrap_graph_node(node : @graph.DspNode?) -> @graph.DspNode {
  match node {
    Some(node) => node
    None => abort("expected graph node")
  }
}

///|
fn identity_graph_doc() -> @graph.GraphDocument raise {
  @graph.GraphDocument::of([
    ("osc", @graph.DspNode::oscillator(Waveform::Sine, 440.0)),
    ("gain", @graph.DspNode::gain("osc", 0.5)),
    ("out", @graph.DspNode::output("gain")),
  ])
}

///|
test "GraphDocument exposes named entries and nodes" {
  let doc = identity_graph_doc()
  inspect(doc.revision().value(), content="0")
  inspect(doc.length(), content="3")
  assert_eq(doc.entries().map(entry => entry.0), ["osc", "gain", "out"])
  let gain = unwrap_graph_node(doc.node("gain"))
  inspect(gain.value0(), content="0.5")
  assert_true(doc.contains_node("gain"))
  assert_true(!doc.contains_node("missing"))
}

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

///|
test "GraphDocument edits preserve names and track retired nodes" {
  let doc = identity_graph_doc()
  let replaced = doc.edit([
    @graph.GraphTopologyEdit::replace_node(
      "gain",
      @graph.DspNode::gain("osc", 0.25),
    ),
    @graph.GraphTopologyEdit::rewire_input(
      "out",
      @graph.GraphTopologyInputSlot::Input0,
      "osc",
    ),
  ])
  inspect(replaced.revision().value(), content="1")
  assert_eq(replaced.entries().map(entry => entry.0), ["osc", "gain", "out"])
  inspect(unwrap_graph_node(replaced.node("gain")).value0(), content="0.25")
  assert_eq(unwrap_graph_node(replaced.node("out")).input0(), Some("osc"))
  let deleted = doc.edit([
    @graph.GraphTopologyEdit::delete_node(
      "gain",
      retarget="out",
      slot=@graph.GraphTopologyInputSlot::Input0,
      replacement="osc",
    ),
  ])
  inspect(deleted.length(), content="2")
  assert_true(!deleted.contains_node("gain"))
  assert_true(deleted.contains_retired_node("gain"))
  assert_eq(unwrap_graph_node(deleted.node("out")).input0(), Some("osc"))
  try
    deleted.edit([
      @graph.GraphTopologyEdit::insert_node(
        "gain",
        @graph.DspNode::gain("osc", 0.75),
        retarget="out",
        slot=@graph.GraphTopologyInputSlot::Input0,
      ),
    ])
  catch {
    @graph.GraphDocumentError::RetiredNodeId(value) =>
      inspect(value, content="gain")
    _ => fail("expected retired node id rejection")
  } noraise {
    _ => fail("expected retired node id rejection")
  }
}
