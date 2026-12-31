///|
/// Constant folding pass: walks nodes in order, replacing each node that
/// `fold_constant` folds to a finite value with a new Constant node at its
/// position. Returns (folded_nodes, changed).
fn fold_constants(
  nodes : Array[@model.DspNode[Int32]],
) -> (Array[@model.DspNode[Int32]], Bool) {
  let n = nodes.length()
  // Bail out if nodes are not in topological order (forward references present)
  for i = 0; i < n; i = i + 1 {
    for input in nodes[i].inputs() {
      if input >= i {
        return (nodes, false)
      }
    }
  }
  let folded : Array[@model.DspNode[Int32]] = Array(capacity=n)
  let mut changed = false
  let constant_of = (input : Int32) => {
    if folded[input] is Constant(value~) {
      Some(Float::from_double(value))
    } else {
      None
    }
  }
  for node in nodes {
    if @model.fold_constant(node, constant_of) is Some(result) &&
      result.is_finite() {
      folded.push(@model.DspNode::Constant(value=result.to_double()))
      changed = true
    } else {
      folded.push(node)
    }
  }
  (folded, changed)
}

///|
/// Dead-node elimination pass: the nodes reachable from an output, and each
/// node's position among them, `None` for an unreachable one; `None` when
/// every node is reachable.
fn eliminate_dead(
  nodes : Array[@model.DspNode[Int32]],
) -> (Array[@model.DspNode[Int32]], FixedArray[Int32?])? {
  let n = nodes.length()
  let reachable = FixedArray::make(n, false)
  for i = n - 1; i >= 0; i = i - 1 {
    if nodes[i].kind() is @vocab.NodeKind::Output {
      @model.mark_reachable(nodes, reachable, i)
    }
  }
  guard reachable.contains(false) else { return None }
  let position = FixedArray::make(n, 0)
  let live : Array[@model.DspNode[Int32]] = []
  for i = 0; i < n; i = i + 1 {
    if reachable[i] {
      position[i] = live.length()
      live.push(nodes[i])
    }
  }
  // A live node's inputs are live.
  let remapped = live.map(node => {
    @model.map_node_inputs(node, input => position[input])
  })
  let positions = FixedArray::makei(n, i => {
    if reachable[i] {
      Some(position[i])
    } else {
      None
    }
  })
  Some((remapped, positions))
}

///|
/// Optimize a DSP graph by repeatedly applying constant folding and
/// dead-node elimination until a fixpoint is reached.
///
/// Returns (optimized_nodes, index_map) where index_map maps each
/// original node index to its final optimized index, `None` if eliminated.
fn optimize_graph(
  nodes : Array[@model.DspNode[Int32]],
) -> (Array[@model.DspNode[Int32]], FixedArray[Int32?]) {
  let n = nodes.length()
  let mut current = nodes
  let mut index_map = FixedArray::makei(n, i => Some(i))
  // Fixpoint loop
  for round = 0; round < n; round = round + 1 {
    let (folded, fold_changed) = fold_constants(current)
    current = folded
    match eliminate_dead(current) {
      Some((live, positions)) => {
        let before = index_map
        index_map = FixedArray::makei(n, i => {
          before[i].bind(mid => positions[mid])
        })
        current = live
      }
      None => if !fold_changed { break }
    }
  }
  (current, index_map)
}
