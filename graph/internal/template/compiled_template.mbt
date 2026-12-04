///|
/// Topology artifact: an authoring template paired with its optimize_graph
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
  priv index_map : FixedArray[Int32]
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
fn int_fixed_array_equal(
  left : FixedArray[Int32],
  right : FixedArray[Int32],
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
  int_fixed_array_equal(self.index_map, other.index_map)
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
  let inputs = nodes.map(node => node.inputs().map(input => rank.at(input)))
  let position = FixedArray::make(count, -1)
  let visited = FixedArray::make(count, false)
  let next_input = FixedArray::make(count, 0)
  let order : Array[Int32] = Array(capacity=count)
  let stack : Array[Int32] = Array(capacity=count)
  for root in 0..<count {
    guard !visited[root] else { continue }
    visited[root] = true
    stack.push(root)
    while stack.last() is Some(node) {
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
    @model.map_node_inputs(nodes[node], input => position[rank.at(input)])
  })
  let names = FixedArray::makei(count, at => sorted[order[at]])
  let (optimized, index_map) = optimize_graph(template)
  { template, names, optimized, index_map, }
}

///|
/// Each node's name, in analysis order.
pub fn AnalyzedGraph::names(self : AnalyzedGraph) -> FixedArray[String] {
  self.names
}

///|
/// The authoring position of the node named `name`, or -1. Allocates nothing.
pub fn AnalyzedGraph::position(self : AnalyzedGraph, name : String) -> Int32 {
  @model.name_position(self.names, name)
}

///|
/// Length of the authoring template snapshot.
pub fn AnalyzedGraph::length(self : AnalyzedGraph) -> Int32 {
  self.template.length()
}

///|
/// Return the authoring node at `index` (panics if out of range; callers
/// are expected to bounds-check first).
pub fn AnalyzedGraph::node_at(
  self : AnalyzedGraph,
  index : Int32,
) -> @model.DspNode[Int32] {
  self.template[index]
}

///|
/// Return the authoring template snapshot.
pub fn AnalyzedGraph::authoring_nodes(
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
/// Return the authoring-to-optimized index map.
pub fn AnalyzedGraph::index_map(self : AnalyzedGraph) -> FixedArray[Int32] {
  self.index_map
}

///|
/// Does authoring index `i` survive the optimizer? Returns false for
/// out-of-range indices (no abort).
pub fn AnalyzedGraph::is_node_live(self : AnalyzedGraph, index : Int32) -> Bool {
  index >= 0 && index < self.index_map.length() && self.index_map[index] >= 0
}

///|
/// Why a node's param is not a parameter target.
#derive(Debug, Eq)
pub(all) enum ParamTargetError {
  UnknownNode
  ParamNotSettable
  /// `optimize_graph` eliminated the node.
  NodeEliminated
}

///|
pub extend ParamTargetError with Eq::{not_equal, equal}

///|
pub extend ParamTargetError with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// The parameter `param` of the node named `name`, resolved once: the node
/// exists, the param is settable, and the node survives the optimizer,
/// checked in that order.
pub fn AnalyzedGraph::param_target(
  self : AnalyzedGraph,
  name : String,
  param : @vocab.GraphParam,
) -> Result[@model.ParamTarget, ParamTargetError] {
  let node = self.position(name)
  guard node >= 0 else { return Err(UnknownNode) }
  guard @model.param_domain(self.template[node], param) is Some(domain) else {
    return Err(ParamNotSettable)
  }
  guard self.index_map[node] >= 0 else { return Err(NodeEliminated) }
  Ok({ node, name, param, domain, })
}

///|
/// Authoring indices of ADSR nodes that survived optimize_graph, ascending.
pub fn AnalyzedGraph::adsr_authoring_indices(
  self : AnalyzedGraph,
) -> FixedArray[Int32] {
  let result = FixedArray::make(self.template.length(), -1)
  let n = for i in 0..<self.template.length(); count = 0 {
    if self.template[i].kind() is @vocab.DspNodeKind::Adsr &&
      self.index_map[i] >= 0 {
      result[count] = i
      continue count + 1
    }
    continue count
  } nobreak {
    count
  }
  let snapshot = FixedArray::make(n, 0)
  for i in 0..<n {
    snapshot[i] = result[i]
  }
  snapshot
}
