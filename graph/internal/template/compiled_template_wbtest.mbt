///|
/// A small acyclic graph of `Int32` node indices in a deterministic random order.
fn random_acyclic_nodes(seed : Int32) -> Array[@model.DspNode[Int32]] {
  let mut state = if seed == 0 { 1 } else { seed }
  fn next(bound : Int32) -> Int32 {
    state = state * 1664525 + 1013904223
    let positive = state & 0x7FFFFFFF
    positive % bound
  }
  let count = 3 + next(8)
  let perm = Array::makei(count, i => i)
  for i in 0..<(count - 1) {
    let j = i + next(count - i)
    let tmp = perm[i]
    perm[i] = perm[j]
    perm[j] = tmp
  }
  let nodes = Array::make(count, @model.DspNode::Constant(value=0.0))
  for rank in 0..<count {
    let idx = perm[rank]
    nodes[idx] = if rank == 0 {
      @model.DspNode::Constant(value=rank.to_double())
    } else if rank == count - 1 {
      @model.DspNode::Output(input=perm[rank - 1])
    } else if rank >= 2 && next(2) == 0 {
      @model.DspNode::Mix(left=perm[next(rank)], right=perm[next(rank)])
    } else {
      @model.DspNode::Gain(input=perm[next(rank)], amount=0.5, envelope=None)
    }
  }
  nodes
}

///|
/// Analysis preserves every node it was given and places every input of an
/// acyclic graph before the node reading it.
fn analysis_places_inputs_first(seed : Int32) -> Bool {
  let nodes = random_acyclic_nodes(seed)
  let (analyzed, positions) = AnalyzedGraph::analyze(nodes)
  guard analyzed.length() == nodes.length() else { return false }
  for position, node in analyzed.template_nodes() {
    let src = analyzed.authoring_index(position)
    guard positions[src] == position else { return false }
    guard @model.map_node_inputs(node, input => analyzed.authoring_index(input)) ==
      nodes[src] else {
      return false
    }
    guard node.inputs().iter().all(input => input < position) else {
      return false
    }
  }
  true
}

///|
test "prop: analysis places every input of an acyclic graph before its reader" {
  @qc.quick_check_fn(analysis_places_inputs_first, max_success=1000)
}

///|
/// An oscillator through a gain to the output, and an envelope nothing reads,
/// which `optimize_graph` eliminates.
fn gain_with_dead_envelope() -> (AnalyzedGraph, FixedArray[Int32]) {
  AnalyzedGraph::analyze([
    @model.DspNode::Noise(seed=1U),
    @model.DspNode::Gain(input=0, amount=0.5, envelope=None),
    @model.DspNode::Adsr(attack=0.01, decay=0.1, sustain=0.5, release=0.2),
    @model.DspNode::Output(input=1),
  ])
}

///|
test "live_position is the optimized position of a live node, None for an eliminated one" {
  let (analyzed, positions) = gain_with_dead_envelope()
  let optimized = analyzed.optimized_nodes()
  for idx in [0, 1, 3] {
    let position = positions[idx]
    let live = analyzed.live_position(position).unwrap()
    assert_true(optimized[live].kind() == analyzed.node_at(position).kind())
  }
  @debug.assert_eq(analyzed.live_position(positions[2]), None)
}
