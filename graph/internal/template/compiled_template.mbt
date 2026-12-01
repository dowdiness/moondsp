///|
/// Topology artifact: template snapshot paired with its optimize_graph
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
  priv template : Array[@model.DspNode]
  priv optimized : Array[@model.DspNode]
  priv index_map : FixedArray[Int32]
}

///|
fn dsp_node_array_equal(
  left : Array[@model.DspNode],
  right : Array[@model.DspNode],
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
  dsp_node_array_equal(self.optimized, other.optimized) &&
  int_fixed_array_equal(self.index_map, other.index_map)
}

///|
pub extend AnalyzedGraph with Eq::{not_equal, equal}

///|
/// Snapshot the template and run optimize_graph once.
///
/// WHY defensive copy: the caller's `template` array is mutable from
/// outside. Without a snapshot, any post-analyze mutation of the source
/// array would corrupt the `self.template` field we rely on for every
/// subsequent query. `optimize_graph` itself does not mutate its input,
/// so the copy is only guarding against caller-side mutation.
///
/// WHY no DspContext: optimize_graph is a pure function of Array[DspNode];
/// sample rate and block size do not affect which nodes survive
/// dead-code elimination. Omitting the context makes analyze infallible
/// and cheap.
pub fn AnalyzedGraph::analyze(
  template : Array[@model.DspNode],
) -> AnalyzedGraph {
  let snapshot = template.map(node => @model.clone_node(node))
  let (optimized, index_map) = optimize_graph(snapshot)
  { template: snapshot, optimized, index_map, }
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
) -> @model.DspNode {
  self.template[index]
}

///|
/// Return the authoring template snapshot.
pub fn AnalyzedGraph::authoring_nodes(
  self : AnalyzedGraph,
) -> Array[@model.DspNode] {
  self.template
}

///|
/// Return the optimized template snapshot.
pub fn AnalyzedGraph::optimized_nodes(
  self : AnalyzedGraph,
) -> Array[@model.DspNode] {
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
/// Why a node's slot is not a parameter target.
#derive(Debug, Eq)
pub(all) enum ParamTargetError {
  NodeOutOfRange
  SlotNotSettable
  /// `optimize_graph` eliminated the node.
  NodeEliminated
}

///|
pub extend ParamTargetError with Eq::{not_equal, equal}

///|
pub extend ParamTargetError with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// The parameter `slot` of authoring node `node`, resolved once: the node is
/// in range, the slot is settable, and the node survives the optimizer,
/// checked in that order.
pub fn AnalyzedGraph::param_target(
  self : AnalyzedGraph,
  node : Int32,
  slot : @model.GraphParamSlot,
) -> Result[@model.ParamTarget, ParamTargetError] {
  guard node >= 0 && node < self.template.length() else {
    return Err(NodeOutOfRange)
  }
  guard @model.param_domain(self.template[node], slot) is Some(domain) else {
    return Err(SlotNotSettable)
  }
  guard self.index_map[node] >= 0 else { return Err(NodeEliminated) }
  Ok({ node, slot, domain, })
}

///|
/// Authoring indices of ADSR nodes that survived optimize_graph,
/// in authoring order. Used by voice/ to gate the surviving ADSRs
/// on note_on / note_off — they call Dsp::gate_on/gate_off
/// which take authoring indices and remap through index_map internally.
///
/// WHY authoring indices, not runtime: Dsp::gate_on/gate_off
/// expect the original authoring index; returning runtime indices
/// would cause voice/ to double-map and target wrong nodes.
///
/// WHY a separate accessor instead of exposing length/node_at:
/// keeps the accessor surface minimal (principle 7). Specific
/// validation patterns get their own public method; generic
/// introspection waits for a concrete consumer.
pub fn AnalyzedGraph::adsr_authoring_indices(
  self : AnalyzedGraph,
) -> FixedArray[Int32] {
  let result = FixedArray::make(self.template.length(), -1)
  let n = for i in 0..<self.template.length(); count = 0 {
    if self.template[i].kind() is @model.DspNodeKind::Adsr &&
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
