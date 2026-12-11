///|
/// Topology artifact: a positioned template paired with its optimize_graph
/// result. Holds the minimum needed to answer post-optimization topology
/// questions ("is this node live?", "how many ADSRs were eliminated?")
/// without allocating runtime buffers or per-voice state.
///
/// WHY a separate artifact from Dsp: Dsp conflates topology
/// with runtime state. Binding validation and pool-level orphan gates only
/// need topology — making that a lightweight standalone type avoids
/// paying for buffers we never use, and keeps the API mono/stereo-agnostic
/// (the same AnalyzedGraph shape applies to any graph variant).
pub struct AnalyzedGraph {
  priv template : Array[@model.DspNode[Int32]]
  /// Each node's name, in analysis order.
  priv names : FixedArray[String]
  priv optimized : Array[@model.DspNode[Int32]]
  /// Each position's optimized position, `None` for an eliminated node.
  priv index_map : FixedArray[Int32?]
  /// Static evaluation rate of each optimized node.
  priv rates : FixedArray[@vocab.SignalRate]
}

///|
fn dsp_node_array_equal(
  left : Array[@model.DspNode[Int32]],
  right : Array[@model.DspNode[Int32]],
) -> Bool {
  if left.length() != right.length() {
    return false
  }
  for index in 0..<left.length() {
    if left[index] != right[index] {
      return false
    }
  }
  true
}

///|
/// Structural equality for analyzed template artifacts.
pub impl Eq for AnalyzedGraph with fn equal(self, other) {
  dsp_node_array_equal(self.template, other.template) &&
  self.names == other.names &&
  dsp_node_array_equal(self.optimized, other.optimized) &&
  self.index_map == other.index_map
}

///|
pub extend AnalyzedGraph with Eq::{not_equal, equal}

///|
/// Position the named nodes of `entries` and pair them with their
/// optimize_graph result. Every input names an entry. Positions follow an
/// order the nodes alone fix: from each name in sorted order, depth first
/// through inputs in input order, a node takes the next position once its
/// inputs have theirs; an input still being visited closes a cycle and is not
/// followed.
pub fn AnalyzedGraph::analyze(
  entries : Map[String, @model.DspNode[String]],
) -> AnalyzedGraph {
  let sorted = entries.keys().to_array()
  sorted.sort()
  let count = sorted.length()
  let rank : Map[String, Int32] = Map([], capacity=count)
  for index, name in sorted {
    rank[name] = index
  }
  let nodes = sorted.map(name => entries.at(name))
  let inputs = nodes.map(node => node.inputs())
  let position = FixedArray::make(count, -1)
  let visited = FixedArray::make(count, false)
  let next_input = FixedArray::make(count, 0)
  let order : Array[Int32] = Array(capacity=count)
  let stack : Array[Int32] = Array(capacity=count)
  for root in 0..<count {
    guard !visited[root] else { continue }
    visited[root] = true
    stack.push(root)
    while !stack.is_empty() {
      let node = stack[stack.length() - 1]
      let at = next_input[node]
      if at < inputs[node].length() {
        next_input[node] = at + 1
        let input = rank.at(inputs[node][at])
        if !visited[input] {
          visited[input] = true
          stack.push(input)
        }
      } else {
        position[node] = order.length()
        order.push(node)
        ignore(stack.pop())
      }
    }
  }
  let template = order.map(node => {
    @model.map_node_inputs(nodes[node], input => position[rank.at(input)])
  })
  let names = FixedArray::makei(count, at => sorted[order[at]])
  let (optimized, index_map) = optimize_graph(template)
  let rates = @model.classify_rates(FixedArray::from_array(optimized))
  { template, names, optimized, index_map, rates, }
}

///|
/// Position the already-indexed nodes of `nodes` directly (without string names
/// or maps) and pair them with their `optimize_graph` result. Returns the
/// analyzed graph and a mapping from each input index `0..<nodes.length()` to
/// its analysis position.
pub fn AnalyzedGraph::analyze_indexed(
  nodes : Array[@model.DspNode[Int32]],
) -> (AnalyzedGraph, FixedArray[Int32]) {
  let count = nodes.length()
  let inputs = nodes.map(node => node.inputs())
  let position = FixedArray::make(count, -1)
  let visited = FixedArray::make(count, false)
  let next_input = FixedArray::make(count, 0)
  let order : Array[Int32] = Array(capacity=count)
  let stack : Array[Int32] = Array(capacity=count)
  for root in 0..<count {
    guard !visited[root] else { continue }
    visited[root] = true
    stack.push(root)
    while !stack.is_empty() {
      let node = stack[stack.length() - 1]
      let at = next_input[node]
      if at < inputs[node].length() {
        next_input[node] = at + 1
        let input = inputs[node][at]
        if !visited[input] {
          visited[input] = true
          stack.push(input)
        }
      } else {
        position[node] = order.length()
        order.push(node)
        ignore(stack.pop())
      }
    }
  }
  let template = order.map(node => {
    @model.map_node_inputs(nodes[node], input => position[input])
  })
  let names = FixedArray::makei(count, at => "n\{order[at]}")
  let (optimized, index_map) = optimize_graph(template)
  let rates = @model.classify_rates(FixedArray::from_array(optimized))
  ({ template, names, optimized, index_map, rates, }, position)
}

///|
/// Each node's name, in analysis order.
pub fn AnalyzedGraph::names(self : AnalyzedGraph) -> FixedArray[String] {
  self.names
}

///|
/// The position of the node named `name`.
pub fn AnalyzedGraph::position(self : AnalyzedGraph, name : String) -> Int32? {
  @model.name_position(self.names, name)
}

///|
/// The number of positioned nodes.
pub fn AnalyzedGraph::length(self : AnalyzedGraph) -> Int32 {
  self.template.length()
}

///|
/// The node at position `index` (panics if out of range; callers
/// are expected to bounds-check first).
pub fn AnalyzedGraph::node_at(
  self : AnalyzedGraph,
  index : Int32,
) -> @model.DspNode[Int32] {
  self.template[index]
}

///|
/// Each node, in analysis order.
pub fn AnalyzedGraph::template_nodes(
  self : AnalyzedGraph,
) -> Array[@model.DspNode[Int32]] {
  self.template
}

///|
/// Return the optimized template snapshot.
pub fn AnalyzedGraph::optimized_nodes(
  self : AnalyzedGraph,
) -> Array[@model.DspNode[Int32]] {
  self.optimized
}

///|
/// The optimized position of the node at `position`, below `length()`;
/// `None` when `optimize_graph` eliminated it.
pub fn AnalyzedGraph::live_position(
  self : AnalyzedGraph,
  position : Int32,
) -> Int32? {
  self.index_map[position]
}

///|
/// Positions of ADSR nodes that survived optimize_graph, ascending.
pub fn AnalyzedGraph::adsr_positions(self : AnalyzedGraph) -> FixedArray[Int32] {
  let positions : Array[Int32] = []
  for i, node in self.template {
    if node.kind() is @vocab.NodeKind::Adsr && self.index_map[i] is Some(_) {
      positions.push(i)
    }
  }
  FixedArray::from_array(positions)
}

///|
/// The statically inferred signal rate of the optimized node at `live`.
pub fn AnalyzedGraph::rate(
  self : AnalyzedGraph,
  live : Int32,
) -> @vocab.SignalRate {
  self.rates[live]
}
