///|
fn analyzed_optimized_graph(
  nodes : Array[@model.DspNode[Int32]],
) -> (Array[@model.DspNode[Int32]], FixedArray[Int32?]) {
  let (analyzed, positions) = AnalyzedGraph::analyze(nodes)
  (
    analyzed.optimized_nodes(),
    FixedArray::makei(nodes.length(), i => analyzed.live_position(positions[i])),
  )
}

///|
test "fold constants: a product of two constants is a constant" {
  let nodes : Array[@model.DspNode[Int32]] = [
    @model.DspNode::Constant(value=3.0),
    @model.DspNode::Constant(value=4.0),
    @model.DspNode::Calculate(left=0, calculation=Multiply, right=1),
    @model.DspNode::Output(input=2),
  ]
  let (optimized, _) = analyzed_optimized_graph(nodes)
  @debug.assert_eq(optimized.length(), 2) // Constant(12) + Output
  assert_true(optimized[0] == @model.DspNode::Constant(value=12.0))
}

///|
test "fold constants: Gain preserves runtime-control identity" {
  let nodes : Array[@model.DspNode[Int32]] = [
    @model.DspNode::Constant(value=10.0),
    @model.DspNode::Gain(input=0, amount=0.5, envelope=None),
    @model.DspNode::Output(input=1),
  ]
  let (optimized, index_map) = analyzed_optimized_graph(nodes)
  @debug.assert_eq(optimized.length(), 3)
  assert_true(optimized[0].kind() is @vocab.NodeKind::Constant)
  assert_true(optimized[1].kind() is @vocab.NodeKind::Gain)
  assert_true(optimized[2].kind() is @vocab.NodeKind::Output)
  @debug.assert_eq(index_map[0], Some(0))
  @debug.assert_eq(index_map[1], Some(1))
  @debug.assert_eq(index_map[2], Some(2))
}

///|
test "fold constants: Clip preserves runtime-control identity" {
  let nodes : Array[@model.DspNode[Int32]] = [
    @model.DspNode::Constant(value=10.0),
    @model.DspNode::Clip(input=0, threshold=3.0),
    @model.DspNode::Output(input=1),
  ]
  let (optimized, index_map) = analyzed_optimized_graph(nodes)
  @debug.assert_eq(optimized.length(), 3)
  assert_true(optimized[0].kind() is @vocab.NodeKind::Constant)
  assert_true(optimized[1].kind() is @vocab.NodeKind::Clip)
  assert_true(optimized[2].kind() is @vocab.NodeKind::Output)
  @debug.assert_eq(index_map[0], Some(0))
  @debug.assert_eq(index_map[1], Some(1))
  @debug.assert_eq(index_map[2], Some(2))
}

///|
test "fold constants: pure arithmetic folds beneath retained Gain" {
  let nodes : Array[@model.DspNode[Int32]] = [
    @model.DspNode::Constant(value=3.0),
    @model.DspNode::Constant(value=4.0),
    @model.DspNode::Calculate(left=0, calculation=Multiply, right=1),
    @model.DspNode::Gain(input=2, amount=0.5, envelope=None),
    @model.DspNode::Output(input=3),
  ]
  let (optimized, index_map) = analyzed_optimized_graph(nodes)
  @debug.assert_eq(optimized.length(), 3)
  assert_true(optimized[0] == @model.DspNode::Constant(value=12.0))
  assert_true(optimized[1].kind() is @vocab.NodeKind::Gain)
  assert_true(optimized[2].kind() is @vocab.NodeKind::Output)
  @debug.assert_eq(index_map[0], None)
  @debug.assert_eq(index_map[1], None)
  @debug.assert_eq(index_map[2], Some(0))
  @debug.assert_eq(index_map[3], Some(1))
  @debug.assert_eq(index_map[4], Some(2))
}

///|
test "fold constants: stateful nodes not folded" {
  let nodes : Array[@model.DspNode[Int32]] = [
    @model.DspNode::Noise(seed=1U),
    @model.DspNode::Output(input=0),
  ]
  let (optimized, _) = analyzed_optimized_graph(nodes)
  @debug.assert_eq(optimized.length(), 2) // unchanged
}

///|
test "dead-node elimination: removes unreachable nodes" {
  let nodes : Array[@model.DspNode[Int32]] = [
    @model.DspNode::Constant(value=1.0), // 0: reachable
    @model.DspNode::Constant(value=999.0), // 1: dead (not referenced)
    @model.DspNode::Output(input=0), // 2: reachable
  ]
  let (optimized, _) = analyzed_optimized_graph(nodes)
  @debug.assert_eq(optimized.length(), 2) // Constant(1) + Output
}

///|
test "optimize: multi-node constant subgraph collapses" {
  let nodes : Array[@model.DspNode[Int32]] = [
    @model.DspNode::Constant(value=-1.0),
    @model.DspNode::Constant(value=200.0),
    @model.DspNode::Constant(value=300.0),
    @model.DspNode::Calculate(left=0, calculation=Multiply, right=2),
    @model.DspNode::Mix(left=1, right=3),
    @model.DspNode::Output(input=4),
  ]
  let (optimized, _) = analyzed_optimized_graph(nodes)
  assert_true(optimized.length() < nodes.length())
}

///|
test "optimize: index_map tracks original to optimized indices" {
  let nodes : Array[@model.DspNode[Int32]] = [
    @model.DspNode::Constant(value=3.0), // 0 -> folds away
    @model.DspNode::Constant(value=4.0), // 1 -> folds away
    @model.DspNode::Calculate(left=0, calculation=Multiply, right=1), // 2 -> becomes Constant(12.0) at index 0
    @model.DspNode::Output(input=2), // 3 -> Output at index 1
  ]
  let (_, index_map) = analyzed_optimized_graph(nodes)
  // Original indices 0, 1 are eliminated
  // Original index 2 should map to 0 (the folded Constant)
  // Original index 3 should map to 1 (the Output)
  @debug.assert_eq(index_map[0], None)
  @debug.assert_eq(index_map[1], None)
  @debug.assert_eq(index_map[2], Some(0))
  @debug.assert_eq(index_map[3], Some(1))
}

///|
test "optimize: constants fold once a dead cycle is eliminated" {
  let nodes : Array[@model.DspNode[Int32]] = [
    @model.DspNode::Constant(value=3.0),
    @model.DspNode::Constant(value=4.0),
    @model.DspNode::Calculate(left=0, calculation=Multiply, right=1),
    @model.DspNode::Output(input=2),
    @model.DspNode::Gain(input=4, amount=0.5, envelope=None), // reads itself; nothing reads it
  ]
  let (optimized, index_map) = analyzed_optimized_graph(nodes)
  @debug.assert_eq(optimized.length(), 2)
  assert_true(optimized[0] == @model.DspNode::Constant(value=12.0))
  @debug.assert_eq(index_map[2], Some(0))
  @debug.assert_eq(index_map[4], None)
}
