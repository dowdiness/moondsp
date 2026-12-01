///|
fn gid(value : String) -> @identity.GraphNodeId {
  @identity.GraphNodeId::from_string(value) catch {
    _ => abort("expected valid graph node id")
  }
}

///|
fn unwrap_graph_control(control : @graph.GraphControl?) -> @graph.GraphControl {
  match control {
    Some(control) => control
    None => abort("expected graph control")
  }
}

///|
fn unwrap_binding_builder(
  builder : @graph.ControlBindingBuilder[String]?,
) -> @graph.ControlBindingBuilder[String] {
  match builder {
    Some(builder) => builder
    None => abort("expected control binding builder")
  }
}

///|
fn unwrap_graph_node(node : @graph.DspNode?) -> @graph.DspNode {
  match node {
    Some(node) => node
    None => abort("expected graph node")
  }
}

///|
fn identity_graph_nodes() -> Array[@graph.DspNode] {
  [
    @graph.DspNode::oscillator(Waveform::Sine, 440.0),
    @graph.DspNode::gain(0, 0.5),
    @graph.DspNode::output(1),
  ]
}

///|
fn identity_graph_ids() -> Array[@identity.GraphNodeId] {
  [gid("osc"), gid("gain"), gid("out")]
}

///|
fn identity_graph_doc() -> @graph.GraphDocument {
  @graph.GraphDocument::from_nodes(
    ids=identity_graph_ids(),
    nodes=identity_graph_nodes(),
  ) catch {
    error => abort("expected graph template doc, got \{error}")
  }
}

///|
test "GraphDocument maps stable ids to controls, bindings, and compile" {
  let doc = identity_graph_doc()
  let index_map = doc.index_map()
  inspect(doc.revision().value(), content="0")
  inspect(index_map.revision().value(), content="0")
  match index_map.node_index(gid("gain")) {
    Some(index) => inspect(index, content="1")
    None => fail("expected gain index")
  }
  let control = unwrap_graph_control(
    index_map.set_param(gid("gain"), @graph.GraphParamSlot::Value0, 0.25),
  )
  inspect(control.node_index(), content="1")
  inspect(control.value(), content="0.25")
  let builder = unwrap_binding_builder(
    index_map.bind_control(
      @graph.ControlBindingBuilder(),
      "freq",
      gid("osc"),
      @graph.GraphParamSlot::Value0,
    ),
  )
  match builder.build(doc.analyze()) {
    Ok(bindings) => inspect(bindings.length(), content="1")
    Err(error) => abort("expected valid control binding map, got \{error}")
  }
  let context = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  assert_true(doc.compile(context) is Some(_))
}

///|
test "GraphDocument rejects duplicate ids" {
  try
    @graph.GraphDocument::from_nodes(ids=[gid("dup"), gid("dup")], nodes=[
      @graph.DspNode::constant(1.0),
      @graph.DspNode::output(0),
    ])
  catch {
    DuplicateNodeId(value) => inspect(value, content="dup")
    _ => fail("expected duplicate id error")
  } noraise {
    _ => fail("expected duplicate id error")
  }
}

///|
test "GraphDocument replace and rewire preserve stable ids" {
  let doc = identity_graph_doc()
  let replaced = doc.replace_node(gid("gain"), @graph.DspNode::gain(0, 0.25))
  inspect(replaced.revision().value(), content="1")
  match replaced.node_index(gid("gain")) {
    Some(index) => inspect(index, content="1")
    None => fail("expected gain id to survive replacement")
  }
  let gain = unwrap_graph_node(replaced.node_at(gid("gain")))
  inspect(gain.value0(), content="0.25")
  let rewired = replaced.rewire_input(
    gid("out"),
    @graph.GraphTopologyInputSlot::Input0,
    gid("osc"),
  )
  let output = unwrap_graph_node(rewired.node_at(gid("out")))
  inspect(output.input0(), content="0")
  match rewired.node_index(gid("gain")) {
    Some(index) => inspect(index, content="1")
    None => fail("expected gain id to survive rewire")
  }
}

///|
test "GraphDocument insert and delete compact ids without reuse" {
  let base = @graph.GraphDocument::from_nodes(ids=[gid("osc"), gid("out")], nodes=[
    @graph.DspNode::oscillator(Waveform::Sine, 440.0),
    @graph.DspNode::output(0),
  ])
  let inserted = base.insert_node(
    gid("gain"),
    gid("out"),
    @graph.GraphTopologyInputSlot::Input0,
    @graph.DspNode::gain(0, 0.5),
  )
  inspect(inserted.length(), content="3")
  match inserted.node_index(gid("out")) {
    Some(index) => inspect(index, content="1")
    None => fail("expected output id")
  }
  match inserted.node_index(gid("gain")) {
    Some(index) => inspect(index, content="2")
    None => fail("expected inserted gain id")
  }
  let inserted_output = unwrap_graph_node(inserted.node_at(gid("out")))
  inspect(inserted_output.input0(), content="2")
  let deleted = inserted.delete_node(
    gid("gain"),
    gid("out"),
    @graph.GraphTopologyInputSlot::Input0,
    gid("gain"),
  )
  inspect(deleted.length(), content="2")
  assert_true(deleted.node_index(gid("gain")) is None)
  assert_true(deleted.contains_retired_node(gid("gain")))
  let deleted_output = unwrap_graph_node(deleted.node_at(gid("out")))
  inspect(deleted_output.input0(), content="0")
  try
    deleted.insert_node(
      gid("gain"),
      gid("out"),
      @graph.GraphTopologyInputSlot::Input0,
      @graph.DspNode::gain(0, 0.75),
    )
  catch {
    RetiredNodeId(value) => inspect(value, content="gain")
    _ => fail("expected retired id rejection")
  } noraise {
    _ => fail("expected retired id rejection")
  }
}

///|
test "GraphDocument insert and delete chain round trips stable ids" {
  let base = @graph.GraphDocument::from_nodes(ids=[gid("osc"), gid("out")], nodes=[
    @graph.DspNode::oscillator(Waveform::Sine, 440.0),
    @graph.DspNode::output(0),
  ])
  let inserted = base.insert_chain(
    [gid("gain-a"), gid("gain-b")],
    gid("out"),
    @graph.GraphTopologyInputSlot::Input0,
    [@graph.DspNode::gain(0, 0.5), @graph.DspNode::gain(0, 0.8)],
  )
  inspect(inserted.length(), content="4")
  match inserted.node_index(gid("out")) {
    Some(index) => inspect(index, content="1")
    None => fail("expected output id")
  }
  match inserted.node_index(gid("gain-a")) {
    Some(index) => inspect(index, content="2")
    None => fail("expected first chain id")
  }
  match inserted.node_index(gid("gain-b")) {
    Some(index) => inspect(index, content="3")
    None => fail("expected second chain id")
  }
  let first_gain = unwrap_graph_node(inserted.node_at(gid("gain-a")))
  let second_gain = unwrap_graph_node(inserted.node_at(gid("gain-b")))
  let inserted_output = unwrap_graph_node(inserted.node_at(gid("out")))
  inspect(first_gain.input0(), content="0")
  inspect(second_gain.input0(), content="2")
  inspect(inserted_output.input0(), content="3")
  let deleted = inserted.delete_chain(
    gid("gain-a"),
    gid("gain-b"),
    gid("out"),
    @graph.GraphTopologyInputSlot::Input0,
    gid("osc"),
  )
  inspect(deleted.length(), content="2")
  match deleted.node_index(gid("out")) {
    Some(index) => inspect(index, content="1")
    None => fail("expected output id after chain delete")
  }
  assert_true(deleted.node_index(gid("gain-a")) is None)
  assert_true(deleted.node_index(gid("gain-b")) is None)
  assert_true(deleted.contains_retired_node(gid("gain-a")))
  assert_true(deleted.contains_retired_node(gid("gain-b")))
  let deleted_output = unwrap_graph_node(deleted.node_at(gid("out")))
  inspect(deleted_output.input0(), content="0")
  try
    deleted.insert_chain(
      [gid("gain-a"), gid("gain-c")],
      gid("out"),
      @graph.GraphTopologyInputSlot::Input0,
      [@graph.DspNode::gain(0, 0.5), @graph.DspNode::gain(0, 0.8)],
    )
  catch {
    RetiredNodeId(value) => inspect(value, content="gain-a")
    _ => fail("expected retired chain id rejection")
  } noraise {
    _ => fail("expected retired chain id rejection")
  }
}
